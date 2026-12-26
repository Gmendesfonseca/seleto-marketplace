class AllowRefundAndPayoutOutboxEvents < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :outbox_events, "event_type IN ('escrow.funded', 'escrow.released')",
                            name: "outbox_events_event_type_known"
    add_check_constraint :outbox_events,
                         "event_type IN ('escrow.funded', 'escrow.released', 'escrow.refunded', 'payout.paid')",
                         name: "outbox_events_event_type_known"
  end
end
