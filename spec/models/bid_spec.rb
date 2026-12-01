require "rails_helper"

RSpec.describe Bid do
  let(:gig) { create_gig }

  def build_bid(**attrs)
    gig.bids.build({ profile_id: "person-1", amount_cents: 900, message: "Hello" }.merge(attrs))
  end

  it "is valid with a profile and a positive amount, pending by default" do
    bid = build_bid

    expect(bid).to be_valid
    expect(bid.status).to eq("pending")
  end

  it "requires profile_id and a positive integer amount" do
    expect(build_bid(profile_id: nil)).not_to be_valid
    [ 0, -5, nil, 2.5 ].each do |value|
      expect(build_bid(amount_cents: value)).not_to be_valid, "expected #{value.inspect} to be invalid"
    end
  end

  it "only accepts known statuses" do
    expect(build_bid(status: "accepted")).to be_valid
    expect(build_bid(status: "maybe")).not_to be_valid
  end

  it "allows one bid per profile per gig" do
    create_bid(gig, profile_id: "person-1")

    expect(build_bid(profile_id: "person-1")).not_to be_valid
    expect(build_bid(profile_id: "person-2")).to be_valid
    expect(create_gig.bids.build(profile_id: "person-1", amount_cents: 1)).to be_valid
  end

  it "is protected by a unique index as well" do
    create_bid(gig, profile_id: "person-1")

    expect { build_bid(profile_id: "person-1").save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
