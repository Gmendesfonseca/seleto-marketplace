require "rails_helper"

RSpec.describe PspSignature do
  let(:secret) { "whsec" }
  let(:body) { '{"id":"evt_1"}' }
  let(:now) { Time.zone.at(1_800_000_000) }

  def header(timestamp: now.to_i, signature: described_class.sign(secret, timestamp, body))
    "t=#{timestamp},v1=#{signature}"
  end

  def check(header_value, **options)
    described_class.check(header_value, body, secret: secret, now: now, **options)
  end

  it "accepts a valid signature" do
    expect(check(header)).to eq(:ok)
  end

  it "accepts when any of several v1 values matches" do
    expect(check("#{header},v1=deadbeef")).to eq(:ok)
  end

  it "rejects a signature made with another secret" do
    expect(check(header(signature: described_class.sign("other", now.to_i, body)))).to eq(:invalid)
  end

  it "rejects a body that changed after signing" do
    expect(described_class.check(header, '{"id":"evt_2"}', secret: secret, now: now)).to eq(:invalid)
  end

  it "rejects a timestamp that was not the one signed" do
    forged = "t=#{now.to_i + 1},v1=#{described_class.sign(secret, now.to_i, body)}"

    expect(check(forged)).to eq(:invalid)
  end

  it "rejects missing, empty and malformed headers" do
    [ nil, "", "garbage", "t=abc,v1=ff", "v1=ff", "t=#{now.to_i}" ].each do |value|
      expect(check(value)).to eq(:invalid)
    end
  end

  it "rejects everything when no secret is configured" do
    expect(described_class.check(header, body, secret: nil, now: now)).to eq(:invalid)
  end

  it "reports a validly signed old timestamp as stale, at 5 minutes and one second" do
    old = now.to_i - 301

    expect(check(header(timestamp: old))).to eq(:stale)
    expect(check(header(timestamp: now.to_i - 300))).to eq(:ok)
  end

  it "reports a validly signed timestamp from the future as stale" do
    expect(check(header(timestamp: now.to_i + 301))).to eq(:stale)
  end
end
