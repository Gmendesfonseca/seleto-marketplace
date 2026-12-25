require "rails_helper"

RSpec.describe "money check constraints" do
  def refused(record, **columns)
    expect { record.class.transaction(requires_new: true) { record.update_columns(columns) } }
      .to raise_error(ActiveRecord::StatementInvalid)
  end

  it "keeps the dispute and refund columns consistent with the escrow status" do
    escrow = create_escrow("funded")

    refused(escrow, status: "disputed")
    refused(escrow, status: "refunding")
    refused(escrow, status: "refunded")
    refused(escrow, dispute_reason: "half a dispute")
    refused(escrow, disputed_at: Time.current, dispute_reason: "kept while funded", disputed_by: "company")
    refused(escrow, psp_refund_id: "re_1")
    refused(escrow, refunded_at: Time.current)
    refused(create_escrow("disputed"), disputed_by: "nobody")
    refused(create_escrow("disputed"), dispute_reason: " ")
    refused(create_escrow("refunded"), psp_refund_id: nil)
  end

  it "keeps a payout consistent with its status, one per escrow" do
    escrow = create_escrow("released")
    attributes = { amount_cents: 900, currency: "BRL", psp_idempotency_key: "key-1", requested_at: Time.current }
    payout = escrow.create_payout!(attributes)

    refused(payout, status: "paid")
    refused(payout, paid_at: Time.current)
    refused(payout, status: "paid", paid_at: Time.current)
    refused(payout, amount_cents: 0)
    refused(payout, status: "sent")
    expect { Payout.transaction(requires_new: true) { Payout.new(attributes.merge(escrow: escrow)).save!(validate: false) } }
      .to raise_error(ActiveRecord::RecordNotUnique)
  end
end
