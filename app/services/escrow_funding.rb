# How an escrow goes from pending to funded (ADR 0002): the request to the PSP and the event that confirms it.
class EscrowFunding
  # Returns true when a payment was requested, false when there was none left to request.
  def self.request(escrow)
    # Short transaction: stamps the attempt and its idempotency key, then releases the row before the PSP is called.
    idempotency_key = escrow.with_lock { escrow.begin_funding! }
    return false unless idempotency_key

    payment = PspClient.create_payment(
      amount_cents: escrow.amount_cents,
      currency: escrow.currency,
      reference: escrow.id.to_s,
      callback_url: Rails.configuration.x.psp_callback_url,
      idempotency_key: idempotency_key
    )
    escrow.with_lock { escrow.attach_payment!(payment.id) }
    true
  end

  SETTLED_DETAILS = %w[already_funded already_released].freeze

  # Applies the data of a successful payment and returns [status, detail] for the webhook event record.
  # The caller opens the transaction, so the event record and the escrow change commit together.
  def self.settle(data)
    # Lookup by the escrow id echoed as the reference, not by payment id: the funding call does not hold
    # a lock while the PSP answers, so the event can arrive before the payment id is stored.
    escrow = Escrow.lock.find_by(id: data["reference"])
    return [ "ignored", "unknown_payment" ] unless escrow&.payment_matches?(data["payment_id"])
    return [ "processed", "already_#{escrow.status}" ] unless escrow.pending?
    return [ "rejected", "amount_or_currency_mismatch" ] unless escrow.amount_matches?(data["amount_cents"], data["currency"])

    escrow.mark_funded!(data["payment_id"])
    OutboxEvent.record_for!("escrow.funded", escrow)
    [ "processed", nil ]
  end
end
