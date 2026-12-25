class AddDisputeAndRefundToEscrows < ActiveRecord::Migration[8.1]
  def change
    change_table :escrows, bulk: true do |t|
      t.datetime :disputed_at
      t.text :dispute_reason
      t.string :disputed_by
      t.datetime :refund_requested_at
      t.string :refund_idempotency_key
      t.string :psp_refund_id
      t.datetime :refunded_at
    end
    add_index :escrows, :psp_refund_id, unique: true

    remove_check_constraint :escrows, "status IN ('pending', 'funded', 'released')", name: "escrows_status_known"
    add_check_constraint :escrows, "status IN ('pending', 'funded', 'released', 'disputed', 'refunding', 'refunded')",
                         name: "escrows_status_known"

    remove_check_constraint :escrows, "(status IN ('funded', 'released')) = (funded_at IS NOT NULL)",
                            name: "escrows_funded_at_matches_status"
    add_check_constraint :escrows, "(status <> 'pending') = (funded_at IS NOT NULL)", name: "escrows_funded_at_matches_status"

    # A dispute stays on record after the escrow is released or refunded.
    add_check_constraint :escrows, "num_nonnulls(disputed_at, dispute_reason, disputed_by) IN (0, 3)",
                         name: "escrows_dispute_complete"
    add_check_constraint :escrows, "status <> 'disputed' OR disputed_at IS NOT NULL", name: "escrows_disputed_has_dispute"
    add_check_constraint :escrows, "disputed_at IS NULL OR status IN ('disputed', 'released', 'refunding', 'refunded')",
                         name: "escrows_dispute_matches_status"
    add_check_constraint :escrows, "disputed_by IN ('company', 'candidate')", name: "escrows_disputed_by_known"
    add_check_constraint :escrows, "char_length(btrim(dispute_reason)) > 0 AND char_length(dispute_reason) <= 1000",
                         name: "escrows_dispute_reason_length"

    add_check_constraint :escrows, "(status IN ('refunding', 'refunded')) = (refund_requested_at IS NOT NULL)",
                         name: "escrows_refund_requested_at_matches_status"
    add_check_constraint :escrows, "(status IN ('refunding', 'refunded')) = (refund_idempotency_key IS NOT NULL)",
                         name: "escrows_refund_key_matches_status"
    add_check_constraint :escrows, "psp_refund_id IS NULL OR status IN ('refunding', 'refunded')",
                         name: "escrows_psp_refund_id_matches_status"
    add_check_constraint :escrows, "status <> 'refunded' OR psp_refund_id IS NOT NULL", name: "escrows_refunded_has_psp_refund_id"
    add_check_constraint :escrows, "(status = 'refunded') = (refunded_at IS NOT NULL)", name: "escrows_refunded_at_matches_status"
  end
end
