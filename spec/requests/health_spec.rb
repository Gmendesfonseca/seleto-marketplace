require "rails_helper"

RSpec.describe "GET /health", type: :request do
  it "answers 200 without credentials" do
    get "/health"

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("status" => "ok")
  end
end
