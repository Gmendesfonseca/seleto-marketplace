require "rails_helper"

# Real commits and real connections: the test holds the escrow row lock until both requests are waiting on
# a lock, so they are guaranteed to overlap.
RSpec.describe "Concurrent money movements", type: :request do
  self.use_transactional_tests = false

  def purge
    [ OutboxEvent, ProcessedWebhookEvent, Payout, Escrow, Bid, Gig ].each(&:delete_all)
  end

  before { purge }
  after { purge }

  def waiting_on_a_lock
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
    )
  end

  def race(escrow, requests)
    threads = nil
    escrow.with_lock do
      threads = requests.map do |path, headers|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            session = ActionDispatch::Integration::Session.new(Rails.application)
            session.post(path, headers: headers)
            session.response.status
          end
        end
      end
      deadline = 10.seconds.from_now
      sleep(0.05) while ActiveRecord::Base.uncached { waiting_on_a_lock } < requests.size && Time.current < deadline
    end
    threads.map(&:value)
  end

  let(:company) { company_headers(company_id: "company-a") }
  let(:candidate) { candidate_headers(profile_id: "person-1") }

  it "lets only one of a release and a refund happen" do
    escrow = create_escrow("funded")
    allow(PspClient).to receive(:create_refund).and_return(PspClient::Refund.new("re_1", "pending"))
    base = "/gigs/#{escrow.gig_id}/escrow"

    release_status, refund_status = race(escrow, [ [ "#{base}/release", company ], [ "#{base}/refund", candidate ] ])

    case escrow.reload.status
    when "released"
      expect([ release_status, refund_status ]).to eq([ 200, 409 ])
      expect(PspClient).not_to have_received(:create_refund)
      expect(OutboxEvent.pluck(:event_type)).to eq([ "escrow.released" ])
    when "refunding"
      expect([ release_status, refund_status ]).to eq([ 409, 201 ])
      expect(OutboxEvent.count).to eq(0)
    else
      raise "unexpected status #{escrow.status}"
    end
  end

  it "creates one payout, under one idempotency key, for two simultaneous requests" do
    escrow = create_escrow("released")
    keys = Queue.new
    allow(PspClient).to receive(:create_payout) do |idempotency_key:, **|
      keys << idempotency_key
      PspClient::Payout.new("po_1", "pending")
    end
    path = "/gigs/#{escrow.gig_id}/escrow/payout"

    statuses = race(escrow, [ [ path, candidate ], [ path, candidate ] ])

    expect(statuses).to all(be_in([ 200, 201 ]))
    expect(Payout.where(escrow_id: escrow.id).count).to eq(1)
    expect(Array.new(keys.size) { keys.pop }.uniq).to eq([ Payout.sole.psp_idempotency_key ])
  end
end
