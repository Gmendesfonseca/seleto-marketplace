class ProcessedWebhookEvent < ApplicationRecord
  STATUSES = %w[processed rejected ignored].freeze

  validates :event_id, :event_type, presence: true
  validates :status, inclusion: { in: STATUSES }
end
