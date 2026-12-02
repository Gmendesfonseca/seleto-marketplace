require "rails_helper"

RSpec.describe Escrow do
  let(:gig) { create_gig }

  def build_escrow(**attrs)
    Escrow.new({ gig: gig, amount_cents: 900, currency: "BRL" }.merge(attrs))
  end

  it "starts pending and unfunded" do
    escrow = build_escrow.tap(&:save!)

    expect(escrow).to be_pending
    expect(escrow.funded_at).to be_nil
  end

  it "allows one escrow per gig" do
    build_escrow.save!

    expect(build_escrow).not_to be_valid
    expect { build_escrow.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "requires an integer positive amount" do
    expect(build_escrow(amount_cents: 0)).not_to be_valid
    expect(build_escrow(amount_cents: 9.5)).not_to be_valid
  end

  it "keeps psp_payment_id unique" do
    build_escrow(psp_payment_id: "pay_1").save!

    other = Escrow.new(gig: create_gig, amount_cents: 500, currency: "BRL", psp_payment_id: "pay_1")
    expect(other).not_to be_valid
  end

  it "rejects a funded escrow without funded_at at the database" do
    escrow = build_escrow.tap(&:save!)

    expect { escrow.update_columns(status: "funded") }.to raise_error(ActiveRecord::StatementInvalid)
  end

  it "stamps funded_at when marked funded" do
    escrow = build_escrow.tap(&:save!)

    escrow.mark_funded!

    expect(escrow.reload).to be_funded
    expect(escrow.funded_at).to be_within(5.seconds).of(Time.current)
  end

  it "stamps released_at when released and keeps funded_at" do
    escrow = build_escrow.tap(&:save!)
    escrow.mark_funded!

    escrow.release!

    expect(escrow.reload).to be_released
    expect(escrow.released_at).to be_within(5.seconds).of(Time.current)
    expect(escrow.funded_at).to be_present
  end

  it "rejects released_at on an escrow that is not released at the database" do
    escrow = build_escrow.tap(&:save!)

    expect { escrow.update_columns(released_at: Time.current) }.to raise_error(ActiveRecord::StatementInvalid)
  end
end
