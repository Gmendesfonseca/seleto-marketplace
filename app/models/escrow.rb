class Escrow < ApplicationRecord
  class NotFunded < StandardError; end
  class AlreadyReleased < StandardError; end

  belongs_to :gig

  enum :status, { pending: "pending", funded: "funded", released: "released" }, validate: true

  validates :gig_id, uniqueness: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, presence: true
  validates :psp_payment_id, uniqueness: true, allow_nil: true

  # The caller holds the row lock. Returns the idempotency key to charge with, or nil when no payment is left
  # to request. The key is created once, so a retry after a failed or interrupted attempt reuses it.
  def begin_funding!
    return unless pending? && psp_payment_id.nil?

    update!(psp_idempotency_key: SecureRandom.uuid, funding_requested_at: Time.current) if psp_idempotency_key.nil?
    psp_idempotency_key
  end

  # A webhook that arrived first already stored the id; it is not replaced.
  def attach_payment!(payment_id)
    update!(psp_payment_id: payment_id) if psp_payment_id.nil?
  end

  # Without a stored id, a payment is accepted only for an escrow whose funding was requested.
  def payment_matches?(payment_id)
    return psp_payment_id == payment_id if psp_payment_id

    payment_id.is_a?(String) && funding_requested_at.present?
  end

  def amount_matches?(cents, payment_currency)
    cents.is_a?(Integer) && cents == amount_cents && payment_currency == currency
  end

  def mark_funded!(payment_id = psp_payment_id)
    update!(status: "funded", funded_at: Time.current, psp_payment_id: payment_id)
  end

  def release!
    update!(status: "released", released_at: Time.current)
  end

  # Releases under the row lock and writes the ledger event in the same transaction.
  def release_and_record!
    with_lock do
      raise AlreadyReleased if released?
      raise NotFunded unless funded?

      release!
      OutboxEvent.record_for!("escrow.released", self)
    end
  end
end
