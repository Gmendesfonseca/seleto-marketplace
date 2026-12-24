require "rails_helper"

RSpec.describe "List endpoint bounds", type: :request do
  let(:cap) { 100 }

  def insert_gigs(count)
    now = Time.current
    rows = Array.new(count) do |i|
      { company_id: "company-a", title: "Gig #{i}", description: "Work", budget_cents: 1_000, created_at: now, updated_at: now }
    end
    Gig.insert_all!(rows, returning: :id).rows.flatten
  end

  def ids
    response.parsed_body.pluck("id")
  end

  describe "GET /gigs" do
    let!(:gig_ids) { insert_gigs(cap + 1) }

    it "returns at most the cap, newest first" do
      get "/gigs", headers: candidate_headers

      expect(ids).to eq(gig_ids.reverse.first(cap))
    end

    it "continues below the before cursor, also with mine=true" do
      [ {}, { mine: "true" } ].each do |params|
        get "/gigs", params: params.merge(before: gig_ids[1]), headers: company_headers

        expect(ids).to eq([ gig_ids[0] ])
      end
    end

    it "ignores a cursor that is not an integer" do
      [ "abc", [ "1" ] ].each do |cursor|
        get "/gigs", params: { before: cursor }, headers: candidate_headers

        expect(response).to have_http_status(:ok)
        expect(ids.size).to eq(cap)
      end
    end

    it "answers an ordinary list for a cursor beyond the id range" do
      get "/gigs", params: { before: "9" * 30 }, headers: candidate_headers

      expect(response).to have_http_status(:ok)
      expect(ids.size).to eq(cap)
    end
  end

  describe "bid lists" do
    let(:gig_ids) { insert_gigs(cap + 1) }

    def insert_bids(rows)
      now = Time.current
      rows = rows.map { |row| row.merge(amount_cents: 900, created_at: now, updated_at: now) }
      Bid.insert_all!(rows, returning: :id).rows.flatten
    end

    it "caps GET /gigs/:gig_id/bids, oldest first, and continues with the after cursor" do
      bid_ids = insert_bids(Array.new(cap + 1) { |i| { gig_id: gig_ids.first, profile_id: "person-#{i}" } })

      get "/gigs/#{gig_ids.first}/bids", headers: company_headers
      expect(ids).to eq(bid_ids.first(cap))

      get "/gigs/#{gig_ids.first}/bids", params: { after: ids.last }, headers: company_headers
      expect(ids).to eq([ bid_ids.last ])
    end

    it "caps GET /bids/mine, newest first, and continues with the before cursor" do
      bid_ids = insert_bids(gig_ids.map { |gig_id| { gig_id: gig_id, profile_id: "person-1" } })

      get "/bids/mine", headers: candidate_headers
      expect(ids).to eq(bid_ids.reverse.first(cap))

      get "/bids/mine", params: { before: ids.last }, headers: candidate_headers
      expect(ids).to eq([ bid_ids.first ])
    end
  end
end
