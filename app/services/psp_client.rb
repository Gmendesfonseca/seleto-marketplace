require "net/http"

# Talks to the payment provider over HTTP. Every failure mode (network, timeout,
# non-2xx, malformed body) surfaces as PspClient::Error so callers handle one case.
class PspClient
  class Error < StandardError; end

  Payment = Struct.new(:id, :status)
  Refund = Struct.new(:id, :status)
  Payout = Struct.new(:id, :status)

  def self.create_payment(**args)
    new.create_payment(**args)
  end

  def self.create_refund(**args)
    new.create_refund(**args)
  end

  def self.create_payout(**args)
    new.create_payout(**args)
  end

  def initialize(base_url: Rails.configuration.x.psp_url)
    @base_url = base_url
  end

  # In all three, the idempotency key makes a repeated call return the same object instead of moving money twice.
  def create_payment(amount_cents:, currency:, reference:, callback_url:, idempotency_key:)
    body = { amount_cents: amount_cents, currency: currency, reference: reference, callback_url: callback_url }
    Payment.new(*post("/payments", body, idempotency_key))
  end

  def create_refund(payment_id:, amount_cents:, currency:, idempotency_key:)
    body = { payment_id: payment_id, amount_cents: amount_cents, currency: currency }
    Refund.new(*post("/refunds", body, idempotency_key))
  end

  def create_payout(reference:, amount_cents:, currency:, idempotency_key:)
    body = { reference: reference, amount_cents: amount_cents, currency: currency }
    Payout.new(*post("/payouts", body, idempotency_key))
  end

  private

  # Returns [id, status].
  def post(path, payload, idempotency_key)
    uri = URI.join(@base_url, path)
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Idempotency-Key" => idempotency_key)
    request.body = payload.to_json

    response = Net::HTTP.start(uri.host, uri.port, open_timeout: 3, read_timeout: 5) { |http| http.request(request) }
    raise Error, "PSP answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    body = JSON.parse(response.body)
    [ body.fetch("id"), body["status"] ]
  rescue SocketError, SystemCallError, Timeout::Error, IOError, JSON::ParserError, KeyError => e
    raise Error, "PSP unreachable or malformed answer: #{e.class}"
  end
end
