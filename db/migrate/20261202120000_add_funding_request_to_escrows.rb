class AddFundingRequestToEscrows < ActiveRecord::Migration[8.1]
  def change
    add_column :escrows, :psp_idempotency_key, :string
    add_column :escrows, :funding_requested_at, :datetime
  end
end
