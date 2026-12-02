require "rails_helper"
require "open3"

RSpec.describe "PSP_WEBHOOK_SECRET at boot" do
  def boot_production(webhook_secret)
    env = { "RAILS_ENV" => "production", "SECRET_KEY_BASE" => "x" * 64, "JWT_SECRET" => "a-secret",
            "PSP_WEBHOOK_SECRET" => webhook_secret }
    Open3.capture2e(env, "bin/rails", "runner", "puts :booted", chdir: Rails.root.to_s)
  end

  it "refuses to boot in production without PSP_WEBHOOK_SECRET" do
    output, status = boot_production(nil)

    expect(status).not_to be_success
    expect(output).to include("PSP_WEBHOOK_SECRET")
  end
end
