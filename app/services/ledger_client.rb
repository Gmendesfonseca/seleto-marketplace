require "net/http"

# Reads account balances from the ledger over HTTP. Network failures, timeouts, 5xx answers, a malformed
# body and a missing LEDGER_URL all surface as LedgerClient::Error. An account the ledger does not know yet is nil.
class LedgerClient
  class Error < StandardError; end

  def self.balance(account)
    new.balance(account)
  end

  def initialize(base_url: Rails.configuration.x.ledger_url)
    @base_url = base_url
  end

  def balance(account)
    raise Error, "LEDGER_URL is not set" if @base_url.blank?

    uri = URI.join(@base_url, "/balances/#{ERB::Util.url_encode(account)}")
    response = Net::HTTP.start(uri.host, uri.port, open_timeout: 1, read_timeout: 2) do |http|
      http.request(Net::HTTP::Get.new(uri, "Accept" => "application/json"))
    end

    return if response.is_a?(Net::HTTPNotFound)
    raise Error, "Ledger answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    Integer(JSON.parse(response.body).fetch("balanceCents"))
  rescue SocketError, SystemCallError, Timeout::Error, IOError, URI::InvalidURIError,
         JSON::ParserError, KeyError, TypeError, ArgumentError => e
    raise Error, "Ledger unreachable or malformed answer: #{e.class}"
  end
end
