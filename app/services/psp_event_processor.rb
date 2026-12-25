# Applies one verified PSP event. Each event id is stored once (unique index), so a
# redelivery is answered as a duplicate and changes nothing. The event row and the
# change it causes commit together, so a failure rolls both back and the PSP retries.
class PspEventProcessor
  HANDLERS = {
    "payment.succeeded" => EscrowFunding, "refund.succeeded" => EscrowRefund, "payout.succeeded" => EscrowPayout
  }.freeze

  def self.call(event)
    new(event).call
  end

  def initialize(event)
    @event = event
    @data = event["data"].is_a?(Hash) ? event["data"] : {}
  end

  def call
    ProcessedWebhookEvent.transaction(requires_new: true) do
      record = ProcessedWebhookEvent.create!(
        event_id: @event["id"], event_type: @event["type"], psp_payment_id: @data["payment_id"], status: "ignored"
      )
      status, detail = apply
      record.update!(status: status, detail: detail)
      # An "already_..." detail is a new event id for money that has moved on; it is answered like a redelivery.
      detail.to_s.start_with?("already_") ? "duplicate" : status
    end
  rescue ActiveRecord::RecordNotUnique
    "duplicate"
  end

  private

  def apply
    handler = HANDLERS[@event["type"]]
    return [ "ignored", "unsupported_event_type" ] unless handler

    status, detail = handler.settle(@data)
    if status == "ignored"
      subject = @data["payment_id"] || @data["reference"]
      Rails.logger.warn("PSP event #{@event['id']} references an #{detail.tr('_', ' ')} #{subject.inspect}")
    end
    [ status, detail ]
  end
end
