module GigHelpers
  def create_gig(**attrs)
    Gig.create!({ company_id: "company-a", title: "Open gig", description: "Work", budget_cents: 1_000 }.merge(attrs))
  end

  def create_bid(gig, profile_id: "person-1", **attrs)
    gig.bids.create!({ profile_id: profile_id, amount_cents: 900, message: "I can do it" }.merge(attrs))
  end
end

RSpec.configure { |config| config.include GigHelpers }
