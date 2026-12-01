class CreateBids < ActiveRecord::Migration[8.1]
  def change
    create_table :bids do |t|
      t.references :gig, null: false, foreign_key: true
      t.string :profile_id, null: false
      t.integer :amount_cents, null: false
      t.text :message
      t.string :status, null: false, default: "pending"
      t.timestamps
    end

    add_index :bids, %i[gig_id profile_id], unique: true
    add_check_constraint :bids, "amount_cents > 0", name: "bids_amount_cents_positive"
    add_check_constraint :bids, "status IN ('pending', 'accepted', 'rejected')", name: "bids_status_known"
  end
end
