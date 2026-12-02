require "spec_helper"

RSpec.describe Psp::Signer do
  let(:body) { '{"id":"evt_1"}' }
  let(:now) { Time.at(1_800_000_000) }

  it "signs timestamp.body with HMAC-SHA256 as a t=,v1= header" do
    expected = OpenSSL::HMAC.hexdigest("SHA256", "whsec", "1800000000.#{body}")

    expect(described_class.header("whsec", body, now: now)).to eq("t=1800000000,v1=#{expected}")
  end

  it "changes the signature with the secret, the body and the timestamp" do
    base = described_class.signature("whsec", 1, body)

    expect(described_class.signature("other", 1, body)).not_to eq(base)
    expect(described_class.signature("whsec", 1, "#{body} ")).not_to eq(base)
    expect(described_class.signature("whsec", 2, body)).not_to eq(base)
  end
end
