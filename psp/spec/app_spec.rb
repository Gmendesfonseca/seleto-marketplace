require "spec_helper"

RSpec.describe Psp::App do
  let(:store) { Psp::Store.new }
  let(:deliverer) { instance_double(Psp::Deliverer, deliver: nil) }
  let(:scheduled) { [] }
  let(:app) do
    described_class.new(store: store, deliverer: deliverer, delay: 2.5,
                        scheduler: ->(delay, &work) { scheduled << [ delay, work ] },
                        payout_callback_url: "http://app/webhooks/psp")
  end
  let(:payload) do
    { amount_cents: 900, currency: "BRL", reference: "7", callback_url: "http://app/webhooks/psp" }
  end

  def post_payment(body = payload, key: "escrow-7")
    headers = key ? { "HTTP_IDEMPOTENCY_KEY" => key } : {}
    response = Rack::MockRequest.new(app).post("/payments", headers.merge(input: body.to_json))
    [ response.status, JSON.parse(response.body) ]
  end

  def post_to(path, body, key: "k-1")
    response = Rack::MockRequest.new(app).post(path, "HTTP_IDEMPOTENCY_KEY" => key, input: body.to_json)
    [ response.status, JSON.parse(response.body) ]
  end

  def paid_payment
    _, body = post_payment
    scheduled.shift.last.call
    body
  end

  it "creates a pending payment and schedules the delivery after the delay" do
    status, body = post_payment

    expect(status).to eq(201)
    expect(body).to include("status" => "pending", "amount_cents" => 900, "duplicate_deliveries" => 3)
    expect(body["id"]).to start_with("pay_")
    expect(scheduled.map(&:first)).to eq([ 2.5 ])
  end

  it "settles and delivers when the scheduled work runs" do
    _, body = post_payment

    scheduled.first.last.call

    expect(deliverer).to have_received(:deliver).with(store.find(body["id"]))
    expect(store.find(body["id"]).status).to eq("succeeded")
  end

  it "returns the same payment for a repeated Idempotency-Key and schedules nothing new" do
    first_status, first = post_payment
    second_status, second = post_payment

    expect([ first_status, second_status ]).to eq([ 201, 200 ])
    expect(second["id"]).to eq(first["id"])
    expect(scheduled.size).to eq(1)
  end

  it "answers 422 when a key is reused with different parameters" do
    post_payment
    status, body = post_payment(payload.merge(amount_cents: 1))

    expect(status).to eq(422)
    expect(body).to eq("error" => "idempotency_key_reused")
  end

  it "requires an Idempotency-Key" do
    status, = post_payment(payload, key: nil)

    expect(status).to eq(400)
    expect(scheduled).to be_empty
  end

  it "honors a per-request duplicate_deliveries knob and validates it" do
    _, body = post_payment(payload.merge(duplicate_deliveries: 5))
    expect(body["duplicate_deliveries"]).to eq(5)

    [ 0, 21, "3" ].each do |bad|
      status, = post_payment(payload.merge(duplicate_deliveries: bad), key: "k-#{bad}")
      expect(status).to eq(422)
    end
  end

  it "rejects an invalid amount or a missing field" do
    [ { amount_cents: 0 }, { amount_cents: 9.5 }, { currency: nil }, { callback_url: "" } ].each_with_index do |change, i|
      status, = post_payment(payload.merge(change), key: "bad-#{i}")
      expect(status).to eq(422)
    end
  end

  it "shows a payment with its delivery counters" do
    _, body = post_payment

    response = Rack::MockRequest.new(app).get("/payments/#{body['id']}")

    expect(response.status).to eq(200)
    expect(JSON.parse(response.body)).to include("id" => body["id"], "attempts" => 0, "deliveries" => 0)
    expect(Rack::MockRequest.new(app).get("/payments/pay_unknown").status).to eq(404)
  end

  it "answers a health check and 404 elsewhere" do
    expect(Rack::MockRequest.new(app).get("/health").status).to eq(200)
    expect(Rack::MockRequest.new(app).get("/nope").status).to eq(404)
  end

  it "refunds a succeeded payment to its callback URL, once per Idempotency-Key" do
    payment = paid_payment
    body = { payment_id: payment["id"], amount_cents: 900, currency: "BRL" }

    first_status, first = post_to("/refunds", body)
    second_status, second = post_to("/refunds", body)

    expect([ first_status, second_status ]).to eq([ 201, 200 ])
    expect(second["id"]).to eq(first["id"])
    expect(first["id"]).to start_with("re_")
    expect(scheduled.size).to eq(1)

    scheduled.first.last.call
    refund = store.find(first["id"])
    expect(deliverer).to have_received(:deliver).with(refund)
    expect(refund).to have_attributes(status: "succeeded", callback_url: "http://app/webhooks/psp",
                                      event_type: "refund.succeeded")
    expect(refund.event_data).to eq(refund_id: refund.id, payment_id: payment["id"], amount_cents: 900, currency: "BRL")
  end

  it "refuses to refund an unknown or unsettled payment, or a different amount or currency" do
    _, pending = post_payment
    expect(post_to("/refunds", { payment_id: pending["id"], amount_cents: 900, currency: "BRL" }).first).to eq(422)
    scheduled.shift.last.call

    [ { payment_id: "pay_nope" }, { amount_cents: 899 }, { currency: "USD" } ].each_with_index do |change, i|
      body = { payment_id: pending["id"], amount_cents: 900, currency: "BRL" }.merge(change)
      expect(post_to("/refunds", body, key: "bad-#{i}").first).to eq(422)
    end
    expect(scheduled).to be_empty
  end

  it "pays out to the configured callback URL, once per Idempotency-Key" do
    body = { reference: "3", amount_cents: 900, currency: "BRL" }

    first_status, first = post_to("/payouts", body)
    second_status, = post_to("/payouts", body)
    reused_status, = post_to("/payouts", body.merge(amount_cents: 1))

    expect([ first_status, second_status, reused_status ]).to eq([ 201, 200, 422 ])
    expect(first["id"]).to start_with("po_")
    scheduled.first.last.call
    payout = store.find(first["id"])
    expect(payout).to have_attributes(callback_url: "http://app/webhooks/psp", event_type: "payout.succeeded")
    expect(payout.event_data).to eq(payout_id: payout.id, reference: "3", amount_cents: 900, currency: "BRL")
    expect(JSON.parse(Rack::MockRequest.new(app).get("/payouts/#{payout.id}").body)).to include("id" => payout.id)
  end

  it "does not let one Idempotency-Key span two kinds of request" do
    post_payment(key: "shared")

    expect(post_to("/payouts", { reference: "3", amount_cents: 900, currency: "BRL" }, key: "shared").first).to eq(422)
  end
end
