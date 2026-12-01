require "rails_helper"

RSpec.describe ApplicationController, type: :controller do
  controller do
    def index
      render json: {
        sub: current_sub,
        profile_id: current_profile_id,
        company_id: current_company_id
      }
    end
  end

  def call_with(headers)
    headers.each { |name, value| request.headers[name] = value }
    get :index
  end

  it "exposes sub, profileId and companyId from a valid access token" do
    call_with(company_headers(company_id: "company-a"))

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(
      "sub" => "user-company-a", "profile_id" => "company-a", "company_id" => "company-a"
    )
  end

  it "reads a null companyId as no company" do
    call_with(candidate_headers(profile_id: "person-1"))

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("profile_id" => "person-1", "company_id" => nil)
  end

  {
    "a missing header" => -> { {} },
    "a non-Bearer scheme" => -> { { "Authorization" => "Basic abc" } },
    "a malformed token" => -> { bearer("not-a-jwt") },
    "a refresh token" => -> { candidate_headers(typ: "refresh") },
    "an untyped token" => -> { candidate_headers(typ: nil) },
    "a token signed with another secret" => -> { candidate_headers(secret: "other-secret") },
    "an expired token" => -> { candidate_headers(exp: 1.minute.ago.to_i) },
    "a token without expiry" => -> { candidate_headers(exp: nil) }
  }.each do |label, headers|
    it "answers 401 for #{label}" do
      call_with(instance_exec(&headers))

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "unauthorized")
    end
  end

  it "answers 401 for an unsigned token with alg none" do
    call_with(bearer(token_for(secret: nil, algorithm: "none")))

    expect(response).to have_http_status(:unauthorized)
  end

  it "answers 401 for an HS512 token signed with the right secret" do
    call_with(candidate_headers(algorithm: "HS512"))

    expect(response).to have_http_status(:unauthorized)
  end

  it "answers 401 when sub or profileId is missing" do
    call_with(bearer(JWT.encode({ typ: "access", exp: 1.hour.from_now.to_i }, JwtHelpers::SECRET, "HS256")))

    expect(response).to have_http_status(:unauthorized)
  end
end
