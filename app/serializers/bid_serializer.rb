module BidSerializer
  def self.call(bid)
    bid.slice(:id, :gig_id, :profile_id, :amount_cents, :message, :status, :created_at)
  end
end
