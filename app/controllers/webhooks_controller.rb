# Unknown payments answer 200 on purpose: a non-2xx makes the PSP retry for days an event
# we can never match. The event is stored as ignored/unknown_payment and logged instead.
class WebhooksController < ApplicationController
  skip_before_action :authenticate!

  def psp
    body = request.raw_post
    case PspSignature.check(request.headers["Psp-Signature"], body, secret: Rails.configuration.x.psp_webhook_secret)
    when :invalid then return render json: { error: "invalid_signature" }, status: :unauthorized
    when :stale then return render json: { error: "stale_timestamp" }, status: :bad_request
    end

    event = parse(body)
    return render json: { error: "invalid_payload" }, status: :bad_request unless event

    render json: { status: PspEventProcessor.call(event) }
  end

  private

  def parse(body)
    event = JSON.parse(body)
    event if event.is_a?(Hash) && event["id"].is_a?(String) && event["type"].is_a?(String)
  rescue JSON::ParserError
    nil
  end
end
