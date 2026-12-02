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
      status
    end
  rescue ActiveRecord::RecordNotUnique
    "duplicate"
  end

  private

  def apply
    return [ "ignored", "unsupported_event_type" ] unless @event["type"] == "payment.succeeded"

    # Lookup by the escrow id echoed as the reference, not by payment id: the funding call holds
    # this row lock until the payment id is committed, so the webhook cannot race past it.
    escrow = Escrow.lock.find_by(id: @data["reference"])
    unless escrow && escrow.psp_payment_id == @data["payment_id"]
      Rails.logger.warn("PSP event #{@event['id']} references an unknown payment #{@data['payment_id'].inspect}")
      return [ "ignored", "unknown_payment" ]
    end

    return [ "ignored", "already_funded" ] if escrow.funded?
    return [ "rejected", "amount_or_currency_mismatch" ] unless matches?(escrow)

    escrow.mark_funded!
    [ "processed", nil ]
  end

  def matches?(escrow)
    amount = @data["amount_cents"]
    amount.is_a?(Integer) && amount == escrow.amount_cents && @data["currency"] == escrow.currency
  end
end
