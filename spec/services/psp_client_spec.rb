require "rails_helper"

RSpec.describe PspClient do
  subject(:client) { described_class.new(base_url: "http://psp.test:4000") }

  let(:http) { instance_double(Net::HTTP) }
  let(:args) do
    { amount_cents: 900, currency: "BRL", reference: "7", callback_url: "http://app/webhooks/psp", idempotency_key: "escrow-7" }
  end

  def stub_response(response)
    allow(Net::HTTP).to receive(:start).and_yield(http)
    allow(http).to receive(:request) { |request| @request = request; response }
  end

  def http_response(klass, body)
    klass.new("1.1", "200", "").tap { |r| allow(r).to receive(:body).and_return(body) }
  end

  it "posts the payment with the idempotency key and returns the PSP payment" do
    stub_response(http_response(Net::HTTPCreated, { id: "pay_1", status: "pending" }.to_json))

    payment = client.create_payment(**args)

    expect(payment).to have_attributes(id: "pay_1", status: "pending")
    expect(@request["Idempotency-Key"]).to eq("escrow-7")
    expect(@request.path).to eq("/payments")
    expect(JSON.parse(@request.body)).to eq(
      "amount_cents" => 900, "currency" => "BRL", "reference" => "7", "callback_url" => "http://app/webhooks/psp"
    )
  end

  it "raises PspClient::Error on a non-2xx answer" do
    stub_response(http_response(Net::HTTPInternalServerError, "{}"))

    expect { client.create_payment(**args) }.to raise_error(PspClient::Error)
  end

  it "raises PspClient::Error on a malformed body" do
    stub_response(http_response(Net::HTTPCreated, "not json"))

    expect { client.create_payment(**args) }.to raise_error(PspClient::Error)
  end

  it "raises PspClient::Error when the PSP is unreachable" do
    allow(Net::HTTP).to receive(:start).and_raise(Errno::ECONNREFUSED)

    expect { client.create_payment(**args) }.to raise_error(PspClient::Error)
  end

  it "posts a refund with its idempotency key" do
    stub_response(http_response(Net::HTTPCreated, { id: "re_1", status: "pending" }.to_json))

    refund = client.create_refund(payment_id: "pay_1", amount_cents: 900, currency: "BRL", idempotency_key: "key-r")

    expect(refund).to have_attributes(id: "re_1", status: "pending")
    expect([ @request.path, @request["Idempotency-Key"] ]).to eq([ "/refunds", "key-r" ])
    expect(JSON.parse(@request.body)).to eq("payment_id" => "pay_1", "amount_cents" => 900, "currency" => "BRL")
  end

  it "posts a payout with its idempotency key" do
    stub_response(http_response(Net::HTTPCreated, { id: "po_1", status: "pending" }.to_json))

    payout = client.create_payout(reference: "3", amount_cents: 900, currency: "BRL", idempotency_key: "key-p")

    expect(payout).to have_attributes(id: "po_1", status: "pending")
    expect([ @request.path, @request["Idempotency-Key"] ]).to eq([ "/payouts", "key-p" ])
    expect(JSON.parse(@request.body)).to eq("reference" => "3", "amount_cents" => 900, "currency" => "BRL")
  end
end
