class Escrow < ApplicationRecord
  # Why the current status refuses a transition. The code is what the API answers.
  class Conflict < StandardError
    CODES = {
      "pending" => "escrow_not_funded", "disputed" => "already_disputed", "released" => "already_released",
      "refunding" => "refund_in_progress", "refunded" => "already_refunded"
    }.freeze

    attr_reader :code

    def initialize(code)
      @code = code
      super
    end
  end

  belongs_to :gig
  has_one :payout, dependent: :destroy

  enum :status, { pending: "pending", funded: "funded", released: "released", disputed: "disputed",
                  refunding: "refunding", refunded: "refunded" }, validate: true

  validates :gig_id, uniqueness: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :currency, presence: true
  validates :psp_payment_id, uniqueness: true, allow_nil: true
  validates :dispute_reason, presence: true, length: { maximum: 1000 }, if: :disputed?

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

  # Releases under the row lock and writes the ledger event in the same transaction. Releasing a disputed
  # escrow is how the company concedes.
  def release_and_record!
    with_lock do
      require_status!("funded", "disputed")

      release!
      OutboxEvent.record_for!("escrow.released", self)
    end
  end

  # Raises RecordInvalid for a blank or oversized reason.
  def dispute!(reason:, opener:)
    with_lock do
      require_status!("funded")

      update!(status: "disputed", disputed_at: Time.current, dispute_reason: reason, disputed_by: opener)
    end
  end

  # The caller holds the row lock. Moving to refunding before the PSP is asked is what shuts out a release.
  # Returns the idempotency key to refund with, or nil when the PSP already answered with a refund.
  def begin_refund!
    unless refunding?
      require_status!("funded", "disputed")
      update!(status: "refunding", refund_requested_at: Time.current, refund_idempotency_key: SecureRandom.uuid)
    end
    refund_idempotency_key if psp_refund_id.nil?
  end

  def attach_refund!(refund_id)
    update!(psp_refund_id: refund_id) if psp_refund_id.nil?
  end

  # Without a stored id, a refund is accepted only for an escrow whose refund was requested.
  def refund_matches?(refund_id)
    return false unless refund_requested_at
    return psp_refund_id == refund_id if psp_refund_id

    refund_id.is_a?(String)
  end

  def mark_refunded!(refund_id)
    update!(status: "refunded", refunded_at: Time.current, psp_refund_id: refund_id)
  end

  # The caller holds the row lock, so two requests cannot both create one.
  def find_or_create_payout!
    raise Conflict, "escrow_not_released" unless released?

    payout || create_payout!(amount_cents: amount_cents, currency: currency,
                             psp_idempotency_key: SecureRandom.uuid, requested_at: Time.current)
  end

  private

  def require_status!(*allowed)
    raise Conflict, Conflict::CODES.fetch(status) unless allowed.include?(status)
  end
end
