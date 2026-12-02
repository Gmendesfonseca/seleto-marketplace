require "rails_helper"

RSpec.describe "Concurrent accepts", type: :request do
  self.use_transactional_tests = false

  after do
    Escrow.delete_all
    Bid.delete_all
    Gig.delete_all
  end

  it "lets exactly one of two simultaneous accepts win" do
    gig = create_gig(company_id: "company-a")
    bids = [ create_bid(gig, profile_id: "person-1"), create_bid(gig, profile_id: "person-2") ]
    headers = company_headers(company_id: "company-a")
    start = Queue.new

    threads = bids.map do |bid|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          session = ActionDispatch::Integration::Session.new(Rails.application)
          start.pop
          session.post("/gigs/#{gig.id}/bids/#{bid.id}/accept", headers: headers)
          session.response.status
        end
      end
    end
    bids.size.times { start << :go }
    statuses = threads.map(&:value)

    expect(statuses).to contain_exactly(200, 409)
    expect(gig.reload.status).to eq("awarded")
    expect(gig.bids.pluck(:status)).to contain_exactly("accepted", "rejected")
    expect(Escrow.where(gig_id: gig.id).count).to eq(1)
  end
end
