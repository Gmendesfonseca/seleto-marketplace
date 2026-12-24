class Gig < ApplicationRecord
  class NotOpen < StandardError; end
  class OwnGig < StandardError; end

  enum :status, { open: "open", awarded: "awarded" }, validate: true

  validates :company_id, :title, :description, presence: true
  validates :budget_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, inclusion: { in: %w[BRL] }

  has_many :bids, dependent: :destroy
  has_one :escrow, dependent: :destroy

  # The row lock keeps an award running at the same time from interleaving with the new bid.
  def place_bid(profile_id, attributes)
    with_lock do
      raise OwnGig if profile_id == company_id
      raise NotOpen unless open?

      bids.create(attributes.merge(profile_id: profile_id))
    end
  end

  # Accepting one bid, rejecting the rest and opening the escrow commit together. Of two concurrent
  # awards, the second waits on the row lock and then sees the gig awarded.
  def award!(bid_id)
    with_lock do
      raise NotOpen unless open?

      bid = bids.find(bid_id)
      bids.where.not(id: bid.id).update_all(status: "rejected", updated_at: Time.current)
      bid.update!(status: "accepted")
      update!(status: "awarded")
      create_escrow!(amount_cents: bid.amount_cents, currency: currency)
      bid
    end
  end
end
