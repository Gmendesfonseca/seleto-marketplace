class CreateGigs < ActiveRecord::Migration[8.1]
  def change
    create_table :gigs do |t|
      t.string :company_id, null: false
      t.string :title, null: false
      t.text :description, null: false
      t.integer :budget_cents, null: false
      t.string :currency, null: false, default: "BRL"
      t.string :status, null: false, default: "open"
      t.timestamps
    end

    add_index :gigs, :company_id
    add_index :gigs, :status
    add_check_constraint :gigs, "budget_cents > 0", name: "gigs_budget_cents_positive"
    add_check_constraint :gigs, "status IN ('open', 'awarded')", name: "gigs_status_known"
  end
end
