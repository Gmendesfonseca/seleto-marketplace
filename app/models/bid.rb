class Bid < ApplicationRecord
  belongs_to :gig

  enum :status, { pending: "pending", accepted: "accepted", rejected: "rejected" }, validate: true

  validates :profile_id, presence: true, uniqueness: { scope: :gig_id }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
end
