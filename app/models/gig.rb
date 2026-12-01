class Gig < ApplicationRecord
  STATUSES = %w[open awarded].freeze

  validates :company_id, :title, :description, presence: true
  validates :budget_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, inclusion: { in: %w[BRL] }
  validates :status, inclusion: { in: STATUSES }

  scope :open_gigs, -> { where(status: "open") }

  def open?
    status == "open"
  end
end
