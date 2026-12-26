# How a funded or disputed escrow goes back to the company (ADR 0004): the request to the PSP and the event
# that confirms it.
class EscrowRefund
  # Returns true when a refund was requested, false when the PSP had already answered one.
  def self.request(escrow)
    # Short transaction: the escrow is refunding and has its key before the PSP is called without a lock.
    idempotency_key = escrow.with_lock { escrow.begin_refund! }
    return false unless idempotency_key

    refund = PspClient.create_refund(payment_id: escrow.psp_payment_id, amount_cents: escrow.amount_cents,
                                     currency: escrow.currency, idempotency_key: idempotency_key)
    escrow.with_lock { escrow.attach_refund!(refund.id) }
    true
  end

  # Same contract as EscrowFunding.settle.
  def self.settle(data)
    escrow = data["payment_id"].is_a?(String) && Escrow.lock.find_by(psp_payment_id: data["payment_id"])
    return [ "ignored", "unknown_refund" ] unless escrow && escrow.refund_matches?(data["refund_id"])
    return [ "processed", "already_refunded" ] if escrow.refunded?
    return [ "rejected", "amount_or_currency_mismatch" ] unless escrow.amount_matches?(data["amount_cents"], data["currency"])

    escrow.mark_refunded!(data["refund_id"])
    OutboxEvent.record_for!("escrow.refunded", escrow)
    [ "processed", nil ]
  end
end
