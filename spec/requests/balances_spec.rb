require "rails_helper"

RSpec.describe "GET /gigs/:gig_id/balances", type: :request do
  let(:gig) { create_gig(company_id: "company-a", status: "awarded") }
  let(:owner) { company_headers(company_id: "company-a") }

  before do
    create_bid(gig, profile_id: "person-1", status: "accepted")
    create_bid(gig, profile_id: "person-2", status: "rejected")
    Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL")
    allow(LedgerClient).to receive(:balance) { |account| { "escrow:#{gig.id}" => 900, "candidate_payable:person-1" => 0 }[account] }
  end

  def balances(headers: owner, gig_id: gig.id)
    get "/gigs/#{gig_id}/balances", headers: headers
  end

  it "answers the owning company with both balances" do
    balances

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(
      "escrow" => { "account" => "escrow:#{gig.id}", "balance_cents" => 900 },
      "candidate_payable" => { "account" => "candidate_payable:person-1", "balance_cents" => 0 }
    )
  end

  it "answers the candidate whose bid was accepted" do
    balances(headers: candidate_headers(profile_id: "person-1"))

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("escrow", "balance_cents")).to eq(900)
  end

  it "answers 404 to a rejected candidate" do
    balances(headers: candidate_headers(profile_id: "person-2"))

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq("error" => "not_found")
  end

  it "answers 404 to a candidate who never bid" do
    balances(headers: candidate_headers(profile_id: "person-9"))

    expect(response).to have_http_status(:not_found)
  end

  it "answers 404 to another company" do
    balances(headers: company_headers(company_id: "company-b"))

    expect(response).to have_http_status(:not_found)
    expect(LedgerClient).not_to have_received(:balance)
  end

  it "answers 404 for an unknown gig" do
    balances(gig_id: 0)

    expect(response).to have_http_status(:not_found)
  end

  it "answers 401 without a token" do
    get "/gigs/#{gig.id}/balances"

    expect(response).to have_http_status(:unauthorized)
  end

  it "answers 409 gig_not_awarded to the owner of a gig with no accepted bid" do
    open_gig = create_gig(company_id: "company-a")
    create_bid(open_gig, profile_id: "person-1")

    balances(gig_id: open_gig.id)

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "gig_not_awarded")
  end

  it "answers 404 to a pending bidder on a gig that is not awarded" do
    open_gig = create_gig(company_id: "company-a")
    create_bid(open_gig, profile_id: "person-1")

    balances(gig_id: open_gig.id, headers: candidate_headers(profile_id: "person-1"))

    expect(response).to have_http_status(:not_found)
  end

  it "reports null for an account the ledger does not know yet" do
    allow(LedgerClient).to receive(:balance).and_return(nil)

    balances

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.values.pluck("balance_cents")).to eq([ nil, nil ])
  end

  it "answers 502 ledger_unavailable when the ledger fails" do
    allow(LedgerClient).to receive(:balance).and_raise(LedgerClient::Error)

    balances

    expect(response).to have_http_status(:bad_gateway)
    expect(response.parsed_body).to eq("error" => "ledger_unavailable")
  end

  it "answers 502 ledger_unavailable when LEDGER_URL is unset" do
    allow(LedgerClient).to receive(:balance).and_call_original
    allow(Rails.configuration.x).to receive(:ledger_url).and_return(nil)

    balances

    expect(response).to have_http_status(:bad_gateway)
    expect(response.parsed_body).to eq("error" => "ledger_unavailable")
  end
end
