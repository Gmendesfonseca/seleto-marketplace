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

    # Lookup by the escrow id echoed as the reference, not by payment id: the funding call does not hold
    # a lock while the PSP answers, so the event can arrive before the payment id is stored.
    escrow = Escrow.lock.find_by(id: @data["reference"])
    unless escrow && payment_matches?(escrow)
      Rails.logger.warn("PSP event #{@event['id']} references an unknown payment #{@data['payment_id'].inspect}")
      return [ "ignored", "unknown_payment" ]
    end

    return [ "ignored", "already_funded" ] if escrow.funded?
    return [ "rejected", "amount_or_currency_mismatch" ] unless matches?(escrow)

    escrow.mark_funded!(@data["payment_id"])
    OutboxEvent.record_for!("escrow.funded", escrow)
    [ "processed", nil ]
  end

  # Without a stored id the event is accepted only for an escrow whose funding was requested.
  def payment_matches?(escrow)
    return escrow.psp_payment_id == @data["payment_id"] if escrow.psp_payment_id

    @data["payment_id"].is_a?(String) && escrow.funding_requested_at.present?
  end

  def matches?(escrow)
    amount = @data["amount_cents"]
    amount.is_a?(Integer) && amount == escrow.amount_cents && @data["currency"] == escrow.currency
  end
end
