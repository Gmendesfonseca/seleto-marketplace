class CreatePayouts < ActiveRecord::Migration[8.1]
  def change
    create_table :payouts do |t|
      t.references :escrow, null: false, foreign_key: true, index: { unique: true }
      t.integer :amount_cents, null: false
      t.string :currency, null: false
      t.string :status, null: false, default: "pending"
      t.string :psp_idempotency_key, null: false
      t.string :psp_payout_id, index: { unique: true }
      t.datetime :requested_at, null: false
      t.datetime :paid_at
      t.timestamps
    end

    add_check_constraint :payouts, "amount_cents > 0", name: "payouts_amount_cents_positive"
    add_check_constraint :payouts, "status IN ('pending', 'paid')", name: "payouts_status_known"
    add_check_constraint :payouts, "(status = 'paid') = (paid_at IS NOT NULL)", name: "payouts_paid_at_matches_status"
    add_check_constraint :payouts, "status <> 'paid' OR psp_payout_id IS NOT NULL", name: "payouts_paid_has_psp_payout_id"
  end
end
