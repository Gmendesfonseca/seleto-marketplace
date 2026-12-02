class CreateOutboxEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :outbox_events, id: :uuid do |t|
      t.string :event_type, null: false
      t.jsonb :payload, null: false
      t.datetime :occurred_at, null: false
      t.datetime :published_at
      t.integer :attempts, null: false, default: 0
      t.text :last_error
      t.datetime :next_attempt_at, null: false, default: -> { "now()" }
    end

    add_index :outbox_events, :next_attempt_at, where: "published_at IS NULL", name: "index_outbox_events_unpublished"
    add_check_constraint :outbox_events, "event_type IN ('escrow.funded', 'escrow.released')",
                         name: "outbox_events_event_type_known"
  end
end
