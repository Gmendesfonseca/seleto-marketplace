require "rails_helper"

RSpec.describe "Gigs", type: :request do
  let(:gig_params) { { title: "Logo", description: "Design a logo", budget_cents: 5_000 } }

  describe "POST /gigs" do
    it "creates an open BRL gig owned by the token's company" do
      post "/gigs", params: gig_params.merge(company_id: "spoofed"), headers: company_headers(company_id: "company-a"), as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include(
        "company_id" => "company-a", "title" => "Logo", "budget_cents" => 5_000,
        "currency" => "BRL", "status" => "open"
      )
      expect(Gig.count).to eq(1)
    end

    it "answers 403 to a candidate" do
      post "/gigs", params: gig_params, headers: candidate_headers, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(Gig.count).to eq(0)
    end

    it "answers 401 without a token" do
      post "/gigs", params: gig_params, as: :json

      expect(response).to have_http_status(:unauthorized)
    end

    it "answers 422 with errors for invalid input" do
      post "/gigs", params: gig_params.merge(budget_cents: 0, title: ""), headers: company_headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"].keys).to contain_exactly("budget_cents", "title")
    end
  end

  describe "GET /gigs" do
    it "lists only open gigs, newest first, to any authenticated user" do
      older = create_gig(title: "Older")
      newer = create_gig(title: "Newer", company_id: "company-b")
      create_gig(title: "Taken", status: "awarded")

      [ candidate_headers, company_headers(company_id: "company-z") ].each do |headers|
        get "/gigs", headers: headers

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.pluck("id")).to eq([ newer.id, older.id ])
      end
    end

    describe "?mine=true" do
      it "lists every gig of the company in any status, newest first, and no other company's" do
        open_gig = create_gig(title: "Open")
        awarded = create_gig(title: "Awarded", status: "awarded")
        create_gig(title: "Other", company_id: "company-b")

        get "/gigs", params: { mine: "true" }, headers: company_headers(company_id: "company-a")

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.pluck("id")).to eq([ awarded.id, open_gig.id ])
        expect(response.parsed_body.first).to include("title" => "Awarded", "status" => "awarded")
      end

      it "answers 403 to a candidate" do
        get "/gigs", params: { mine: "true" }, headers: candidate_headers

        expect(response).to have_http_status(:forbidden)
        expect(response.parsed_body).to eq("error" => "forbidden")
      end

      it "keeps the open-gigs behaviour for any other value" do
        open_gig = create_gig(title: "Open")
        create_gig(title: "Taken", status: "awarded")

        get "/gigs", params: { mine: "false" }, headers: candidate_headers

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body.pluck("id")).to eq([ open_gig.id ])
      end
    end

    it "answers 401 without a token" do
      get "/gigs"

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
