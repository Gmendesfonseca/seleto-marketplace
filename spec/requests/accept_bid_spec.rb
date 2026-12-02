require "rails_helper"

RSpec.describe "POST /gigs/:gig_id/bids/:id/accept", type: :request do
  let(:gig) { create_gig(company_id: "company-a") }
  let!(:winner) { create_bid(gig, profile_id: "person-1") }
  let!(:loser) { create_bid(gig, profile_id: "person-2") }
  let(:owner) { company_headers(company_id: "company-a") }

  def accept(bid, headers: owner, gig_id: gig.id)
    post "/gigs/#{gig_id}/bids/#{bid.id}/accept", headers: headers
  end

  it "awards the gig, accepts the bid and rejects the others" do
    accept(winner)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include(
      "gig" => include("id" => gig.id, "status" => "awarded"),
      "bid" => include("id" => winner.id, "status" => "accepted")
    )
    expect(gig.reload.status).to eq("awarded")
    expect(winner.reload.status).to eq("accepted")
    expect(loser.reload.status).to eq("rejected")
  end

  it "creates a pending escrow for the accepted amount in the same transaction" do
    accept(winner)

    escrow = gig.reload.escrow
    expect(escrow).to have_attributes(
      amount_cents: winner.amount_cents, currency: gig.currency, status: "pending", psp_payment_id: nil
    )
  end

  it "creates no escrow when the accept is refused" do
    accept(winner, headers: company_headers(company_id: "company-b"))

    expect(Escrow.count).to eq(0)
  end

  it "keeps a single escrow after a second accept" do
    accept(winner)
    accept(loser)

    expect(Escrow.where(gig_id: gig.id).pluck(:amount_cents)).to eq([ winner.amount_cents ])
  end

  it "answers 409 to a second accept and leaves the first result untouched" do
    accept(winner)
    accept(loser)

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "gig_already_awarded")
    expect(winner.reload.status).to eq("accepted")
    expect(loser.reload.status).to eq("rejected")
  end

  it "answers 409 to repeating the same accept" do
    accept(winner)
    accept(winner)

    expect(response).to have_http_status(:conflict)
  end

  it "answers 404 to another company and changes nothing" do
    accept(winner, headers: company_headers(company_id: "company-b"))

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq("error" => "not_found")
    expect(gig.reload.status).to eq("open")
    expect([ winner.reload.status, loser.reload.status ]).to eq(%w[pending pending])
  end

  it "answers 404 for a bid that belongs to another gig" do
    other_bid = create_bid(create_gig(company_id: "company-a"), profile_id: "person-9")

    accept(other_bid)

    expect(response).to have_http_status(:not_found)
    expect(gig.reload.status).to eq("open")
  end

  it "answers 404 for an unknown bid" do
    post "/gigs/#{gig.id}/bids/0/accept", headers: owner

    expect(response).to have_http_status(:not_found)
  end

  it "answers 403 to a candidate, even the bidder" do
    accept(winner, headers: candidate_headers(profile_id: "person-1"))

    expect(response).to have_http_status(:forbidden)
    expect(gig.reload.status).to eq("open")
  end

  it "answers 401 without a token" do
    accept(winner, headers: {})

    expect(response).to have_http_status(:unauthorized)
  end

  it "locks the gig row for the whole decision" do
    statements = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| statements << payload[:sql] }

    accept(winner)

    ActiveSupport::Notifications.unsubscribe(subscriber)
    expect(statements).to include(a_string_matching(/FROM "gigs".*FOR UPDATE/m))
  end
end
