require "spec_helper"

RSpec.describe Psp::Deliverer do
  let(:store) { Psp::Store.new }
  let(:duplicates) { 3 }
  let(:payment) do
    store.create("k", amount_cents: 900, currency: "BRL", reference: "7", callback_url: "http://app/webhooks/psp",
                      duplicate_deliveries: duplicates).first
  end
  let(:calls) { [] }
  let(:sleeps) { [] }
  let(:statuses) { [] }
  let(:http) do
    lambda do |url, body, headers|
      calls << { url: url, body: body, headers: headers }
      statuses.empty? ? 200 : statuses.shift
    end
  end
  let(:clock) { -> { Time.at(1_800_000_000) } }

  def deliverer(**options)
    described_class.new(secret: "whsec", store: store, http: http, sleeper: ->(seconds) { sleeps << seconds },
                        clock: clock, **options)
  end

  it "sends the same event id the requested number of times, each correctly signed" do
    deliverer.deliver(payment)

    expect(calls.size).to eq(3)
    expect(calls.map { |call| JSON.parse(call[:body])["id"] }.uniq).to eq([ payment.event_id ])
    expect(JSON.parse(calls.first[:body])).to eq(
      "id" => payment.event_id, "type" => "payment.succeeded",
      "data" => { "payment_id" => payment.id, "reference" => "7", "amount_cents" => 900, "currency" => "BRL" }
    )
    calls.each do |call|
      expect(call[:url]).to eq("http://app/webhooks/psp")
      expect(call[:headers]["Psp-Signature"]).to eq(Psp::Signer.header("whsec", call[:body], now: clock.call))
    end
    expect(payment).to have_attributes(attempts: 3, deliveries: 3)
    expect(sleeps).to be_empty
  end

  context "with a single delivery requested" do
    let(:duplicates) { 1 }

    it "retries a non-2xx answer with exponential backoff until it succeeds" do
      statuses.push(500, 503, 200)

      deliverer.deliver(payment)

      expect(calls.size).to eq(3)
      expect(sleeps).to eq([ 0.5, 1.0 ])
      expect(payment).to have_attributes(attempts: 3, deliveries: 1)
    end

    it "retries when the connection fails" do
      statuses.push(nil, 200)

      deliverer.deliver(payment)

      expect(payment).to have_attributes(attempts: 2, deliveries: 1)
    end

    it "gives up after max_attempts and never sleeps after the last one" do
      statuses.push(500, 500, 500, 500)

      deliverer(max_attempts: 3).deliver(payment)

      expect(calls.size).to eq(3)
      expect(sleeps).to eq([ 0.5, 1.0 ])
      expect(payment).to have_attributes(attempts: 3, deliveries: 0)
    end

    it "caps the backoff" do
      expect(deliverer(base_delay: 1.0, max_delay: 4.0).backoff(10)).to eq(4.0)
    end
  end
end
