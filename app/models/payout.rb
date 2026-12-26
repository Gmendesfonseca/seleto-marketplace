class Payout < ApplicationRecord
  belongs_to :escrow

  enum :status, { pending: "pending", paid: "paid" }, validate: true

  validates :escrow_id, uniqueness: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, :psp_idempotency_key, :requested_at, presence: true
  validates :psp_payout_id, uniqueness: true, allow_nil: true

  # A webhook that arrived first already stored the id; it is not replaced.
  def attach_payout!(payout_id)
    update!(psp_payout_id: payout_id) if psp_payout_id.nil?
  end

  def payout_matches?(payout_id)
    return psp_payout_id == payout_id if psp_payout_id

    payout_id.is_a?(String)
  end

  def amount_matches?(cents, payout_currency)
    cents.is_a?(Integer) && cents == amount_cents && payout_currency == currency
  end

  def mark_paid!(payout_id)
    update!(status: "paid", paid_at: Time.current, psp_payout_id: payout_id)
  end
end
