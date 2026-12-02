require "json"
require "rack"

module Psp
  # Fake payment provider. POST /payments creates a pending payment (Idempotency-Key required),
  # then settles it after `delay` seconds by delivering the signed webhook in the background.
  class App
    DEFAULT_DUPLICATES = 3
    MAX_DUPLICATES = 20

    def self.from_env(env = ENV)
      store = Store.new
      deliverer = Deliverer.new(
        secret: env.fetch("PSP_WEBHOOK_SECRET"), store: store,
        max_attempts: Integer(env.fetch("PSP_MAX_ATTEMPTS", 5)),
        base_delay: Float(env.fetch("PSP_RETRY_BASE_DELAY", 0.5))
      )
      new(store: store, deliverer: deliverer, delay: Float(env.fetch("PSP_DELIVERY_DELAY", 1.0)),
          default_duplicates: Integer(env.fetch("PSP_DUPLICATE_DELIVERIES", DEFAULT_DUPLICATES)))
    end

    def initialize(store:, deliverer:, delay: 1.0, default_duplicates: DEFAULT_DUPLICATES,
                   scheduler: ->(delay, &work) { Thread.new { sleep(delay); work.call } })
      @store = store
      @deliverer = deliverer
      @delay = delay
      @default_duplicates = default_duplicates
      @scheduler = scheduler
    end

    def call(env)
      request = Rack::Request.new(env)
      route = [ request.request_method, request.path_info ]

      if route == [ "GET", "/health" ]
        json(200, status: "ok")
      elsif route == [ "POST", "/payments" ]
        create_payment(request)
      elsif route.first == "GET" && (match = route.last.match(%r{\A/payments/([\w-]+)\z}))
        show_payment(match[1])
      else
        json(404, error: "not_found")
      end
    end

    private

    def create_payment(request)
      key = request.get_header("HTTP_IDEMPOTENCY_KEY").to_s
      return json(400, error: "idempotency_key_required") if key.empty?

      params = parse(request.body.read)
      return json(422, error: "invalid_payment") unless params

      payment, created = @store.create(key, params)
      settle_later(payment) if created
      json(created ? 201 : 200, payment.as_json)
    rescue Store::KeyReused
      json(422, error: "idempotency_key_reused")
    end

    def show_payment(id)
      payment = @store.find(id)
      payment ? json(200, payment.as_json) : json(404, error: "not_found")
    end

    def settle_later(payment)
      @scheduler.call(@delay) do
        payment.status = "succeeded"
        @deliverer.deliver(payment)
      end
    end

    def parse(raw)
      body = JSON.parse(raw)
      return unless body.is_a?(Hash)

      duplicates = body.fetch("duplicate_deliveries", @default_duplicates)
      amount = body["amount_cents"]
      return unless amount.is_a?(Integer) && amount.positive?
      return unless duplicates.is_a?(Integer) && duplicates.between?(1, MAX_DUPLICATES)
      return unless %w[currency reference callback_url].all? { |field| body[field].is_a?(String) && !body[field].empty? }

      { amount_cents: amount, currency: body["currency"], reference: body["reference"],
        callback_url: body["callback_url"], duplicate_deliveries: duplicates }
    rescue JSON::ParserError
      nil
    end

    def json(status, payload)
      [ status, { "content-type" => "application/json" }, [ payload.to_json ] ]
    end
  end
end
