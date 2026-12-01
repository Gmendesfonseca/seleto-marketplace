require "rails_helper"

RSpec.describe Gig do
  def build_gig(**attrs)
    described_class.new({ company_id: "company-a", title: "Logo", description: "Design a logo", budget_cents: 5_000 }.merge(attrs))
  end

  it "is valid with the required fields and defaults to open BRL" do
    gig = build_gig

    expect(gig).to be_valid
    expect(gig.status).to eq("open")
    expect(gig.currency).to eq("BRL")
  end

  it "requires company_id, title and description" do
    gig = build_gig(company_id: nil, title: "", description: nil)

    expect(gig).not_to be_valid
    expect(gig.errors.attribute_names).to contain_exactly(:company_id, :title, :description)
  end

  it "requires a positive integer budget" do
    [ 0, -1, nil, 1.5 ].each do |value|
      expect(build_gig(budget_cents: value)).not_to be_valid, "expected #{value.inspect} to be invalid"
    end
  end

  it "only accepts BRL" do
    expect(build_gig(currency: "USD")).not_to be_valid
  end

  it "only accepts open or awarded as status" do
    expect(build_gig(status: "awarded")).to be_valid
    expect(build_gig(status: "closed")).not_to be_valid
  end
end
