require "rails_helper"

RSpec.describe LedgerClient do
  subject(:client) { described_class.new(base_url: "http://ledger.test:8080") }

  let(:http) { instance_double(Net::HTTP) }

  def stub_response(response)
    allow(Net::HTTP).to receive(:start).and_yield(http)
    allow(http).to receive(:request) { |request| @request = request; response }
  end

  def http_response(klass, body = "")
    klass.new("1.1", "200", "").tap { |r| allow(r).to receive(:body).and_return(body) }
  end

  it "reads the balance of an account" do
    stub_response(http_response(Net::HTTPOK, { account: "escrow:7", balanceCents: 900 }.to_json))

    expect(client.balance("escrow:7")).to eq(900)
    expect(@request.path).to eq("/balances/escrow%3A7")
  end

  it "uses short timeouts" do
    stub_response(http_response(Net::HTTPOK, { balanceCents: 1 }.to_json))

    client.balance("escrow:7")

    expect(Net::HTTP).to have_received(:start).with("ledger.test", 8080, open_timeout: 1, read_timeout: 2)
  end

  it "returns nil when the ledger does not know the account" do
    stub_response(http_response(Net::HTTPNotFound))

    expect(client.balance("escrow:7")).to be_nil
  end

  it "raises LedgerClient::Error on a 5xx answer" do
    stub_response(http_response(Net::HTTPInternalServerError))

    expect { client.balance("escrow:7") }.to raise_error(described_class::Error)
  end

  it "raises LedgerClient::Error on a malformed body" do
    stub_response(http_response(Net::HTTPOK, "not json"))

    expect { client.balance("escrow:7") }.to raise_error(described_class::Error)
  end

  it "raises LedgerClient::Error on a timeout" do
    allow(Net::HTTP).to receive(:start).and_raise(Net::ReadTimeout)

    expect { client.balance("escrow:7") }.to raise_error(described_class::Error)
  end

  it "raises LedgerClient::Error when the connection is refused" do
    allow(Net::HTTP).to receive(:start).and_raise(Errno::ECONNREFUSED)

    expect { client.balance("escrow:7") }.to raise_error(described_class::Error)
  end

  it "raises LedgerClient::Error without a base URL" do
    expect { described_class.new(base_url: nil).balance("escrow:7") }.to raise_error(described_class::Error, /LEDGER_URL/)
  end
end
