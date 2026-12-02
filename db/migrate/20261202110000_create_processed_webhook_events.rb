class CreateProcessedWebhookEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :processed_webhook_events do |t|
      t.string :event_id, null: false
      t.string :event_type, null: false
      t.string :psp_payment_id
      t.string :status, null: false
      t.string :detail
      t.timestamps
    end

    add_index :processed_webhook_events, :event_id, unique: true
    add_check_constraint :processed_webhook_events, "status IN ('processed', 'rejected', 'ignored')",
                         name: "processed_webhook_events_status_known"
  end
end
