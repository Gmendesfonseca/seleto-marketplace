require "openssl"

module Psp
  # Builds the Stripe-style header "t=<unix seconds>,v1=<hex HMAC-SHA256 of "<t>.<body>">".
  module Signer
    def self.signature(secret, timestamp, body)
      OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
    end

    def self.header(secret, body, now: Time.now)
      timestamp = now.to_i
      "t=#{timestamp},v1=#{signature(secret, timestamp, body)}"
    end
  end
end
