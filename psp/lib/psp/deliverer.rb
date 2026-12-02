require "json"
require "net/http"
require "uri"

module Psp
  # Delivers payment.succeeded to the callback URL. The same event (same id) is sent
  # `duplicate_deliveries` times to exercise the receiver's idempotency; each delivery is
  # re-signed and retried with exponential backoff on a non-2xx answer or a network error,
  # up to max_attempts.
  class Deliverer
    def self.post(url, body, headers)
      uri = URI(url)
      request = Net::HTTP::Post.new(uri, headers)
      request.body = body
      Net::HTTP.start(uri.host, uri.port, open_timeout: 3, read_timeout: 5) { |http| http.request(request) }.code.to_i
    rescue SystemCallError, SocketError, Timeout::Error, IOError
      nil
    end

    def initialize(secret:, store:, max_attempts: 5, base_delay: 0.5, max_delay: 8.0, http: self.class.method(:post),
                   sleeper: Kernel.method(:sleep), clock: Time.method(:now))
      @secret = secret
      @store = store
      @max_attempts = max_attempts
      @base_delay = base_delay
      @max_delay = max_delay
      @http = http
      @sleeper = sleeper
      @clock = clock
    end

    def deliver(payment)
      body = event_body(payment)
      payment.duplicate_deliveries.times { deliver_once(payment, body) }
    end

    def backoff(attempt)
      [ @base_delay * (2**(attempt - 1)), @max_delay ].min
    end

    private

    def deliver_once(payment, body)
      @max_attempts.times do |index|
        attempt = index + 1
        status = @http.call(payment.callback_url, body, headers(body))
        delivered = status.is_a?(Integer) && status.between?(200, 299)
        @store.record_attempt(payment, delivered: delivered)
        return true if delivered

        @sleeper.call(backoff(attempt)) if attempt < @max_attempts
      end
      false
    end

    def headers(body)
      { "Content-Type" => "application/json", "Psp-Signature" => Signer.header(@secret, body, now: @clock.call) }
    end

    def event_body(payment)
      { id: payment.event_id, type: "payment.succeeded",
        data: { payment_id: payment.id, reference: payment.reference, amount_cents: payment.amount_cents,
                currency: payment.currency } }.to_json
    end
  end
end
