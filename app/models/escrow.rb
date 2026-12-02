class Escrow < ApplicationRecord
  STATUSES = %w[pending funded released].freeze

  belongs_to :gig

  validates :gig_id, uniqueness: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :psp_payment_id, uniqueness: true, allow_nil: true

  def pending?
    status == "pending"
  end

  def funded?
    status == "funded"
  end

  # The caller holds the row lock. Returns the idempotency key to charge with, or nil when no payment is left
  # to request. The key is created once, so a retry after a failed or interrupted attempt reuses it.
  def begin_funding!
    return unless pending? && psp_payment_id.nil?

    update!(psp_idempotency_key: SecureRandom.uuid, funding_requested_at: Time.current) if psp_idempotency_key.nil?
    psp_idempotency_key
  end

  # A webhook that arrived first already stored the id; it is not replaced.
  def attach_payment!(payment_id)
    update!(psp_payment_id: payment_id) if psp_payment_id.nil?
  end

  def released?
    status == "released"
  end

  def mark_funded!(payment_id = psp_payment_id)
    update!(status: "funded", funded_at: Time.current, psp_payment_id: payment_id)
  end

  def release!
    update!(status: "released", released_at: Time.current)
  end
end
