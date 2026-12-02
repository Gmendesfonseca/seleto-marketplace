class EscrowsController < ApplicationController
  before_action :require_company!

  rescue_from PspClient::Error do
    render json: { error: "psp_unavailable" }, status: :bad_gateway
  end

  def show
    escrow = find_escrow
    render json: EscrowSerializer.call(escrow) if escrow
  end

  def fund
    escrow = find_escrow
    return unless escrow

    key = claim_funding_attempt(escrow)
    store_payment(escrow, request_payment(escrow, key)) if key

    render json: EscrowSerializer.call(escrow.reload), status: key ? :created : :ok
  end

  # A second release answers 409 rather than 200: the money moved once, and a retry should learn that
  # it was already released instead of looking like a fresh success.
  def release
    escrow = find_escrow
    return unless escrow

    Escrow.transaction do
      escrow.lock!

      if escrow.funded?
        escrow.release!
        OutboxEvent.record_for!("escrow.released", escrow)
        render json: EscrowSerializer.call(escrow)
      else
        render json: { error: escrow.released? ? "already_released" : "escrow_not_funded" }, status: :conflict
      end
    end
  end

  private

  def find_escrow
    gig = Gig.where(company_id: current_company_id).find(params[:gig_id])
    escrow = gig.escrow
    render json: { error: "gig_not_awarded" }, status: :conflict unless escrow
    escrow
  end

  # Short transaction: stamps the attempt and its idempotency key, then releases the row before the PSP is called.
  def claim_funding_attempt(escrow)
    Escrow.transaction do
      escrow.lock!
      escrow.begin_funding!
    end
  end

  def request_payment(escrow, idempotency_key)
    PspClient.create_payment(
      amount_cents: escrow.amount_cents,
      currency: escrow.currency,
      reference: escrow.id.to_s,
      callback_url: Rails.configuration.x.psp_callback_url,
      idempotency_key: idempotency_key
    ).id
  end

  def store_payment(escrow, payment_id)
    Escrow.transaction do
      escrow.lock!
      escrow.attach_payment!(payment_id)
    end
  end
end
