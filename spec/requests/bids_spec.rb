require "rails_helper"

RSpec.describe "Bids", type: :request do
  let(:gig) { create_gig(company_id: "company-a") }
  let(:bid_params) { { amount_cents: 900, message: "I can do it" } }

  describe "POST /gigs/:gig_id/bids" do
    it "creates a pending bid for the candidate in the token" do
      post "/gigs/#{gig.id}/bids", params: bid_params.merge(profile_id: "spoofed"), headers: candidate_headers(profile_id: "person-1"), as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include(
        "gig_id" => gig.id, "profile_id" => "person-1", "amount_cents" => 900, "status" => "pending"
      )
    end

    it "answers 403 to a company user, even the owner" do
      post "/gigs/#{gig.id}/bids", params: bid_params, headers: company_headers(company_id: "company-a"), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(gig.bids.count).to eq(0)
    end

    it "answers 403 to a candidate whose profile is the gig's company" do
      post "/gigs/#{gig.id}/bids", params: bid_params, headers: candidate_headers(profile_id: "company-a"), as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it "answers 404 for an unknown gig" do
      post "/gigs/0/bids", params: bid_params, headers: candidate_headers, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it "answers 409 when the gig is already awarded" do
      gig.update!(status: "awarded")

      post "/gigs/#{gig.id}/bids", params: bid_params, headers: candidate_headers, as: :json

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => "gig_not_open")
    end

    it "answers 422 for a second bid by the same profile" do
      create_bid(gig, profile_id: "person-1")

      post "/gigs/#{gig.id}/bids", params: bid_params, headers: candidate_headers(profile_id: "person-1"), as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"]).to have_key("profile_id")
      expect(gig.bids.count).to eq(1)
    end

    it "answers 422 for a non-positive amount" do
      post "/gigs/#{gig.id}/bids", params: bid_params.merge(amount_cents: 0), headers: candidate_headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"]).to have_key("amount_cents")
    end

    it "answers 401 without a token" do
      post "/gigs/#{gig.id}/bids", params: bid_params, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "GET /gigs/:gig_id/bids" do
    it "lists the bids to the owning company" do
      first = create_bid(gig, profile_id: "person-1")
      second = create_bid(gig, profile_id: "person-2")

      get "/gigs/#{gig.id}/bids", headers: company_headers(company_id: "company-a")

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.pluck("id")).to eq([ first.id, second.id ])
    end

    it "answers 404 to another company, without revealing the gig" do
      create_bid(gig)

      get "/gigs/#{gig.id}/bids", headers: company_headers(company_id: "company-b")

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq("error" => "not_found")
    end

    it "answers 404 for an unknown gig, the same as for another company's gig" do
      get "/gigs/0/bids", headers: company_headers(company_id: "company-b")

      expect(response).to have_http_status(:not_found)
    end

    it "answers 403 to a candidate" do
      get "/gigs/#{gig.id}/bids", headers: candidate_headers

      expect(response).to have_http_status(:forbidden)
    end

    it "answers 401 without a token" do
      get "/gigs/#{gig.id}/bids"

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
