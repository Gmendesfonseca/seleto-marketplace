module EscrowSerializer
  def self.call(escrow)
    escrow.slice(:id, :gig_id, :amount_cents, :currency, :status, :psp_payment_id, :funded_at, :released_at)
  end
end
