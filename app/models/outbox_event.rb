# One row per event to publish. It is written in the same transaction as the change it reports, and
# OutboxRelay later sends it to the queue; the row id is the eventId consumers dedupe by.
class OutboxEvent < ApplicationRecord
  TYPES = %w[escrow.funded escrow.released escrow.refunded payout.paid].freeze

  validates :event_type, inclusion: { in: TYPES }

  scope :unpublished, -> { where(published_at: nil) }

  def self.record_for!(type, escrow)
    id = SecureRandom.uuid
    now = Time.current.utc
    gig = escrow.gig
    accepted_bid = gig.bids.find_by!(status: "accepted")

    create!(
      id: id, event_type: type, occurred_at: now,
      payload: {
        eventId: id, type: type, occurredAt: now.iso8601(3),
        data: { gigId: gig.id.to_s, escrowId: escrow.id.to_s, companyId: gig.company_id,
                profileId: accepted_bid.profile_id, amountCents: escrow.amount_cents, currency: escrow.currency }
      }
    )
  end
end
