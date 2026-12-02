require "net/http"

# Talks to the payment provider over HTTP. Every failure mode (network, timeout,
# non-2xx, malformed body) surfaces as PspClient::Error so callers handle one case.
class PspClient
  class Error < StandardError; end

  Payment = Struct.new(:id, :status)

  def self.create_payment(**args)
    new.create_payment(**args)
  end

  def initialize(base_url: Rails.configuration.x.psp_url)
    @base_url = base_url
  end

  # The idempotency key makes a repeated call return the same payment instead of a second charge.
  def create_payment(amount_cents:, currency:, reference:, callback_url:, idempotency_key:)
    uri = URI.join(@base_url, "/payments")
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Idempotency-Key" => idempotency_key)
    request.body = { amount_cents: amount_cents, currency: currency, reference: reference,
                     callback_url: callback_url }.to_json

    response = Net::HTTP.start(uri.host, uri.port, open_timeout: 3, read_timeout: 5) { |http| http.request(request) }
    raise Error, "PSP answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    body = JSON.parse(response.body)
    Payment.new(body.fetch("id"), body["status"])
  rescue SocketError, SystemCallError, Timeout::Error, IOError, JSON::ParserError, KeyError => e
    raise Error, "PSP unreachable or malformed answer: #{e.class}"
  end
end
