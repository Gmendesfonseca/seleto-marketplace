class ProcessedWebhookEvent < ApplicationRecord
  enum :status, { processed: "processed", rejected: "rejected", ignored: "ignored" }, validate: true

  validates :event_id, :event_type, presence: true
end
