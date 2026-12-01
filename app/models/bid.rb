class Bid < ApplicationRecord
  STATUSES = %w[pending accepted rejected].freeze

  belongs_to :gig

  validates :profile_id, presence: true, uniqueness: { scope: :gig_id }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :status, inclusion: { in: STATUSES }
end
