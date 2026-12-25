require "securerandom"

module Psp
  # What every provider object shares: its delivery bookkeeping and the body of GET.
  module Delivery
    def as_json
      { id: id, status: status, amount_cents: amount_cents, currency: currency,
        duplicate_deliveries: duplicate_deliveries, attempts: attempts, deliveries: deliveries }.merge(subject)
    end
  end

  Payment = Struct.new(:id, :event_id, :amount_cents, :currency, :reference, :callback_url, :duplicate_deliveries,
                       :status, :attempts, :deliveries, keyword_init: true) do
    include Delivery

    def self.prefix = "pay"
    def event_type = "payment.succeeded"
    def subject = { reference: reference }
    def event_data = { payment_id: id, reference: reference, amount_cents: amount_cents, currency: currency }
  end

  Refund = Struct.new(:id, :event_id, :amount_cents, :currency, :payment_id, :callback_url, :duplicate_deliveries,
                      :status, :attempts, :deliveries, keyword_init: true) do
    include Delivery

    def self.prefix = "re"
    def event_type = "refund.succeeded"
    def subject = { payment_id: payment_id }
    def event_data = { refund_id: id, payment_id: payment_id, amount_cents: amount_cents, currency: currency }
  end

  Payout = Struct.new(:id, :event_id, :amount_cents, :currency, :reference, :callback_url, :duplicate_deliveries,
                      :status, :attempts, :deliveries, keyword_init: true) do
    include Delivery

    def self.prefix = "po"
    def event_type = "payout.succeeded"
    def subject = { reference: reference }
    def event_data = { payout_id: id, reference: reference, amount_cents: amount_cents, currency: currency }
  end

  # In-memory objects keyed by Idempotency-Key: the same key, kind and parameters return the same object.
  class Store
    KeyReused = Class.new(StandardError)

    def initialize
      @mutex = Mutex.new
      @by_key = {}
      @by_id = {}
    end

    def create(key, params, kind = Payment)
      @mutex.synchronize do
        existing = @by_key[key]
        if existing
          raise KeyReused unless existing[:params] == params && existing[:record].instance_of?(kind)

          return [ existing[:record], false ]
        end

        record = kind.new(id: "#{kind.prefix}_#{SecureRandom.hex(8)}", event_id: "evt_#{SecureRandom.hex(8)}",
                          status: "pending", attempts: 0, deliveries: 0, **params)
        @by_key[key] = { params: params, record: record }
        @by_id[record.id] = record
        [ record, true ]
      end
    end

    def find(id)
      @mutex.synchronize { @by_id[id] }
    end

    def record_attempt(record, delivered:)
      @mutex.synchronize do
        record.attempts += 1
        record.deliveries += 1 if delivered
      end
    end
  end
end
