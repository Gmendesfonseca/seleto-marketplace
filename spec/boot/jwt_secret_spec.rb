require "rails_helper"
require "open3"

RSpec.describe "JWT_SECRET at boot" do
  def boot_production(secret)
    env = { "RAILS_ENV" => "production", "SECRET_KEY_BASE" => "x" * 64, "JWT_SECRET" => secret,
            "PSP_WEBHOOK_SECRET" => "a-webhook-secret" }
    Open3.capture2e(env, "bin/rails", "runner", "puts :booted", chdir: Rails.root.to_s)
  end

  it "refuses to boot in production without JWT_SECRET" do
    output, status = boot_production(nil)

    expect(status).not_to be_success
    expect(output).to include("JWT_SECRET")
  end

  it "boots in production when JWT_SECRET is set" do
    output, status = boot_production("a-secret")

    expect(output).to include("booted")
    expect(status).to be_success
  end
end
