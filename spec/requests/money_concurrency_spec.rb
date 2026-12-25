require "rails_helper"

# Real commits and real connections: the test holds the escrow row lock and starts each request only once the
# one before it is waiting, so the requests overlap and reach the row in a known order.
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

  def wait_until_waiting(count)
    deadline = 10.seconds.from_now
    sleep(0.05) while ActiveRecord::Base.uncached { waiting_on_a_lock } < count && Time.current < deadline
  end

  def race(escrow, requests)
    threads = []
    escrow.with_lock do
      requests.each do |path, headers|
        threads << Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            session = ActionDispatch::Integration::Session.new(Rails.application)
            session.post(path, headers: headers)
            session.response.status
          end
        end
        wait_until_waiting(threads.size)
      end
    end
    threads.map(&:value)
  end

  let(:company) { company_headers(company_id: "company-a") }
  let(:candidate) { candidate_headers(profile_id: "person-1") }

  def release_and_refund(escrow)
    allow(PspClient).to receive(:create_refund).and_return(PspClient::Refund.new("re_1", "pending"))
    base = "/gigs/#{escrow.gig_id}/escrow"
    { release: [ "#{base}/release", company ], refund: [ "#{base}/refund", candidate ] }
  end

  it "refuses a refund that arrives while a release is going through" do
    escrow = create_escrow("funded")
    requests = release_and_refund(escrow)

    expect(race(escrow, requests.values_at(:release, :refund))).to eq([ 200, 409 ])

    expect(escrow.reload).to be_released
    expect(PspClient).not_to have_received(:create_refund)
    expect(OutboxEvent.pluck(:event_type)).to eq([ "escrow.released" ])
  end

  it "refuses a release that arrives while a refund is going through" do
    escrow = create_escrow("funded")
    requests = release_and_refund(escrow)

    expect(race(escrow, requests.values_at(:refund, :release))).to eq([ 201, 409 ])

    expect(escrow.reload).to be_refunding
    expect(OutboxEvent.count).to eq(0)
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
