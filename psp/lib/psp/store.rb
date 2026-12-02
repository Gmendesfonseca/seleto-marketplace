require "securerandom"

module Psp
  Payment = Struct.new(:id, :event_id, :amount_cents, :currency, :reference, :callback_url, :duplicate_deliveries,
                       :status, :attempts, :deliveries, keyword_init: true) do
    def as_json
      { id: id, status: status, amount_cents: amount_cents, currency: currency, reference: reference,
        duplicate_deliveries: duplicate_deliveries, attempts: attempts, deliveries: deliveries }
    end
  end

  # In-memory payments keyed by Idempotency-Key: the same key and parameters return the same payment.
  class Store
    KeyReused = Class.new(StandardError)

    def initialize
      @mutex = Mutex.new
      @by_key = {}
      @by_id = {}
    end

    def create(key, params)
      @mutex.synchronize do
        existing = @by_key[key]
        if existing
          raise KeyReused unless existing[:params] == params

          return [ existing[:payment], false ]
        end

        payment = Payment.new(id: "pay_#{SecureRandom.hex(8)}", event_id: "evt_#{SecureRandom.hex(8)}",
                              status: "pending", attempts: 0, deliveries: 0, **params)
        @by_key[key] = { params: params, payment: payment }
        @by_id[payment.id] = payment
        [ payment, true ]
      end
    end

    def find(id)
      @mutex.synchronize { @by_id[id] }
    end

    def record_attempt(payment, delivered:)
      @mutex.synchronize do
        payment.attempts += 1
        payment.deliveries += 1 if delivered
      end
    end
  end
end
