module EscrowSerializer
  def self.call(escrow)
    escrow.slice(:id, :gig_id, :amount_cents, :currency, :status, :psp_payment_id, :funded_at, :released_at,
                 :disputed_at, :dispute_reason, :disputed_by, :refunded_at)
          .merge("payout_status" => escrow.payout&.status)
  end
end
