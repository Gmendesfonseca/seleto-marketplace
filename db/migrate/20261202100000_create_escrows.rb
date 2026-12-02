class CreateEscrows < ActiveRecord::Migration[8.1]
  def change
    create_table :escrows do |t|
      t.references :gig, null: false, foreign_key: true, index: { unique: true }
      t.integer :amount_cents, null: false
      t.string :currency, null: false
      t.string :status, null: false, default: "pending"
      t.string :psp_payment_id
      t.datetime :funded_at
      t.timestamps
    end

    add_index :escrows, :psp_payment_id, unique: true
    add_check_constraint :escrows, "amount_cents > 0", name: "escrows_amount_cents_positive"
    add_check_constraint :escrows, "status IN ('pending', 'funded')", name: "escrows_status_known"
    add_check_constraint :escrows, "(status = 'funded') = (funded_at IS NOT NULL)", name: "escrows_funded_at_matches_status"
  end
end
