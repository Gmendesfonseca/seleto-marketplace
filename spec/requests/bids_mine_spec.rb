require "rails_helper"

RSpec.describe "GET /bids/mine", type: :request do
  it "lists only the candidate's own bids, newest first, each with a gig summary" do
    first_gig = create_gig(title: "First")
    second_gig = create_gig(title: "Second", status: "awarded")
    older = create_bid(first_gig, profile_id: "person-1")
    newer = create_bid(second_gig, profile_id: "person-1", status: "accepted")
    create_bid(first_gig, profile_id: "person-2")

    get "/bids/mine", headers: candidate_headers(profile_id: "person-1")

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.pluck("id")).to eq([ newer.id, older.id ])
    expect(response.parsed_body.first).to include(
      "profile_id" => "person-1", "status" => "accepted", "amount_cents" => 900,
      "gig" => { "id" => second_gig.id, "title" => "Second", "status" => "awarded" }
    )
  end

  it "answers an empty list when the candidate has not bid" do
    get "/bids/mine", headers: candidate_headers

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq([])
  end

  it "answers 403 to a company user" do
    get "/bids/mine", headers: company_headers

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body).to eq("error" => "forbidden")
  end

  it "answers 401 without a token" do
    get "/bids/mine"

    expect(response).to have_http_status(:unauthorized)
  end
end
