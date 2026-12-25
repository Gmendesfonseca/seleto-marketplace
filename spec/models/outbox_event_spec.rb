require "rails_helper"

RSpec.describe OutboxEvent do
  let(:gig) { create_gig(company_id: "company-a", status: "awarded") }
  let(:escrow) { Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL") }

  before do
    create_bid(gig, profile_id: "person-2", status: "rejected")
    create_bid(gig, profile_id: "person-1", status: "accepted")
  end

  it "records the contract payload, with the accepted bid's profile and the row id as eventId" do
    event = described_class.record_for!("escrow.funded", escrow)

    expect(event.payload).to eq(
      "eventId" => event.id, "type" => "escrow.funded", "occurredAt" => event.payload["occurredAt"],
      "data" => { "gigId" => gig.id.to_s, "escrowId" => escrow.id.to_s, "companyId" => "company-a",
                  "profileId" => "person-1", "amountCents" => 900, "currency" => "BRL" }
    )
    expect(event.id).to match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)
    expect(event.payload["occurredAt"]).to match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\z/)
    expect(Time.iso8601(event.payload["occurredAt"])).to be_within(1.second).of(event.occurred_at)
    expect(event).to have_attributes(event_type: "escrow.funded", published_at: nil, attempts: 0, last_error: nil)
  end

  it "refuses an unknown event type at the database" do
    event = described_class.new(event_type: "escrow.cancelled", payload: {}, occurred_at: Time.current)

    expect { event.save!(validate: false) }
      .to raise_error(ActiveRecord::StatementInvalid)
  end
end
