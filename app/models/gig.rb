class Gig < ApplicationRecord
  enum :status, { open: "open", awarded: "awarded" }, validate: true

  validates :company_id, :title, :description, presence: true
  validates :budget_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, inclusion: { in: %w[BRL] }

  has_many :bids, dependent: :destroy
  has_one :escrow, dependent: :destroy
end
