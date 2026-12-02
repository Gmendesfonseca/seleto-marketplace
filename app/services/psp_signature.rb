require "openssl"

# Verifies a Stripe-style header: "t=<unix seconds>,v1=<hex HMAC-SHA256 of "<t>.<raw body>">".
module PspSignature
  TOLERANCE = 5.minutes

  def self.check(header, body, secret:, now: Time.current)
    timestamp, signatures = parse(header)
    return :invalid if timestamp.nil? || signatures.empty? || secret.blank?

    expected = sign(secret, timestamp, body)
    return :invalid unless signatures.any? { |candidate| ActiveSupport::SecurityUtils.secure_compare(candidate, expected) }

    (now.to_i - timestamp).abs > TOLERANCE ? :stale : :ok
  end

  def self.sign(secret, timestamp, body)
    OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
  end

  def self.parse(header)
    pairs = header.to_s.split(",").filter_map { |part| part.strip.split("=", 2) if part.include?("=") }
    timestamp = pairs.find { |key, _| key == "t" }&.last
    return [ nil, [] ] unless timestamp&.match?(/\A\d+\z/)

    [ timestamp.to_i, pairs.filter_map { |key, value| value if key == "v1" } ]
  end
  private_class_method :parse
end
