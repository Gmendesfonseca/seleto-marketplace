# Applies one verified PSP event. Each event id is stored once (unique index), so a
# redelivery is answered as a duplicate and changes nothing. The event row and the
# escrow change commit together, so a failure rolls both back and the PSP retries.
class PspEventProcessor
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
      # A new event id for an escrow that has moved past pending is answered like a redelivery.
      EscrowFunding::SETTLED_DETAILS.include?(detail) ? "duplicate" : status
    end
  rescue ActiveRecord::RecordNotUnique
    "duplicate"
  end

  private

  def apply
    return [ "ignored", "unsupported_event_type" ] unless @event["type"] == "payment.succeeded"

    status, detail = EscrowFunding.settle(@data)
    if detail == "unknown_payment"
      Rails.logger.warn("PSP event #{@event['id']} references an unknown payment #{@data['payment_id'].inspect}")
    end
    [ status, detail ]
  end
end
