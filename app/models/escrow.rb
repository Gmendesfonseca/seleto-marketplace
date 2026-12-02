class Escrow < ApplicationRecord
  STATUSES = %w[pending funded].freeze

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

  def mark_funded!
    update!(status: "funded", funded_at: Time.current)
  end
end
