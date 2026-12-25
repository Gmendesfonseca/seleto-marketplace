require "json"
require "rack"

module Psp
  # Fake payment provider. POST /payments, /refunds and /payouts create a pending object (Idempotency-Key
  # required), then settle it after `delay` seconds by delivering the signed webhook in the background.
  class App
    DEFAULT_DUPLICATES = 3
    MAX_DUPLICATES = 20

    KINDS = { "payments" => Payment, "refunds" => Refund, "payouts" => Payout }.freeze

    def self.from_env(env = ENV)
      store = Store.new
      deliverer = Deliverer.new(
        secret: env.fetch("PSP_WEBHOOK_SECRET"), store: store,
        max_attempts: Integer(env.fetch("PSP_MAX_ATTEMPTS", 5)),
        base_delay: Float(env.fetch("PSP_RETRY_BASE_DELAY", 0.5))
      )
      new(store: store, deliverer: deliverer, delay: Float(env.fetch("PSP_DELIVERY_DELAY", 1.0)),
          default_duplicates: Integer(env.fetch("PSP_DUPLICATE_DELIVERIES", DEFAULT_DUPLICATES)),
          payout_callback_url: env.fetch("PSP_PAYOUT_CALLBACK_URL", "http://localhost:3000/webhooks/psp"))
    end

    def initialize(store:, deliverer:, delay: 1.0, default_duplicates: DEFAULT_DUPLICATES,
                   payout_callback_url: "http://localhost:3000/webhooks/psp",
                   scheduler: ->(delay, &work) { Thread.new { sleep(delay); work.call } })
      @store = store
      @deliverer = deliverer
      @delay = delay
      @default_duplicates = default_duplicates
      @payout_callback_url = payout_callback_url
      @scheduler = scheduler
    end

    def call(env)
      request = Rack::Request.new(env)
      route = [ request.request_method, request.path_info ]

      if route == [ "GET", "/health" ]
        json(200, status: "ok")
      elsif route.first == "POST" && (kind = KINDS[route.last.delete_prefix("/")])
        create(request, kind)
      elsif route.first == "GET" && (match = route.last.match(%r{\A/(payments|refunds|payouts)/([\w-]+)\z}))
        show(KINDS[match[1]], match[2])
      else
        json(404, error: "not_found")
      end
    end

    private

    def create(request, kind)
      key = request.get_header("HTTP_IDEMPOTENCY_KEY").to_s
      return json(400, error: "idempotency_key_required") if key.empty?

      params = parse(request.body.read, kind)
      return json(422, error: "invalid_#{kind.name.split('::').last.downcase}") unless params

      record, created = @store.create(key, params, kind)
      settle_later(record) if created
      json(created ? 201 : 200, record.as_json)
    rescue Store::KeyReused
      json(422, error: "idempotency_key_reused")
    end

    def show(kind, id)
      record = @store.find(id)
      record.instance_of?(kind) ? json(200, record.as_json) : json(404, error: "not_found")
    end

    def settle_later(record)
      @scheduler.call(@delay) do
        record.status = "succeeded"
        @deliverer.deliver(record)
      end
    end

    def parse(raw, kind)
      body = JSON.parse(raw)
      return unless body.is_a?(Hash)

      duplicates = body.fetch("duplicate_deliveries", @default_duplicates)
      amount = body["amount_cents"]
      return unless amount.is_a?(Integer) && amount.positive?
      return unless duplicates.is_a?(Integer) && duplicates.between?(1, MAX_DUPLICATES)
      return unless filled?(body, "currency")

      target = target_of(body, kind)
      { amount_cents: amount, currency: body["currency"], duplicate_deliveries: duplicates, **target } if target
    rescue JSON::ParserError
      nil
    end

    # What the object is about and where its event goes, or nil when the request does not say.
    def target_of(body, kind)
      if kind == Refund
        refund_target(body)
      elsif kind == Payout
        { reference: body["reference"], callback_url: @payout_callback_url } if filled?(body, "reference")
      elsif filled?(body, "reference") && filled?(body, "callback_url")
        { reference: body["reference"], callback_url: body["callback_url"] }
      end
    end

    # Only a succeeded payment can be refunded, in full, and its event goes where the payment's went.
    def refund_target(body)
      payment = @store.find(body["payment_id"])
      return unless payment.instance_of?(Payment) && payment.status == "succeeded"
      return unless payment.amount_cents == body["amount_cents"] && payment.currency == body["currency"]

      { payment_id: payment.id, callback_url: payment.callback_url }
    end

    def filled?(body, field)
      body[field].is_a?(String) && !body[field].empty?
    end

    def json(status, payload)
      [ status, { "content-type" => "application/json" }, [ payload.to_json ] ]
    end
  end
end
