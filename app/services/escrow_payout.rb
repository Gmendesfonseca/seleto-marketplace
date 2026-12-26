# How a released escrow is paid to the candidate (ADR 0004): the request to the PSP and the event that confirms it.
class EscrowPayout
  # Returns true when a payout was requested, false when the PSP had already answered one.
  def self.request(escrow)
    payout = escrow.with_lock { escrow.find_or_create_payout! }
    return false if payout.psp_payout_id

    answer = PspClient.create_payout(reference: payout.id.to_s, amount_cents: payout.amount_cents,
                                     currency: payout.currency, idempotency_key: payout.psp_idempotency_key)
    payout.with_lock { payout.attach_payout!(answer.id) }
    true
  end

  # Same contract as EscrowFunding.settle.
  def self.settle(data)
    payout = Payout.lock.find_by(id: data["reference"])
    return [ "ignored", "unknown_payout" ] unless payout&.payout_matches?(data["payout_id"])
    return [ "processed", "already_paid" ] if payout.paid?
    return [ "rejected", "amount_or_currency_mismatch" ] unless payout.amount_matches?(data["amount_cents"], data["currency"])

    payout.mark_paid!(data["payout_id"])
    OutboxEvent.record_for!("payout.paid", payout.escrow)
    [ "processed", nil ]
  end
end
