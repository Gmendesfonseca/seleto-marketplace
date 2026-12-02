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

    started = false
    Escrow.transaction do
      # The row stays locked across the PSP call, so a webhook for this payment waits for the stored payment id.
      escrow.lock!
      started = request_payment(escrow) if escrow.pending? && escrow.psp_payment_id.nil?
    end

    render json: EscrowSerializer.call(escrow), status: started ? :created : :ok
  end

  private

  def find_escrow
    gig = Gig.where(company_id: current_company_id).find(params[:gig_id])
    escrow = gig.escrow
    render json: { error: "gig_not_awarded" }, status: :conflict unless escrow
    escrow
  end

  def request_payment(escrow)
    payment = PspClient.create_payment(
      amount_cents: escrow.amount_cents,
      currency: escrow.currency,
      reference: escrow.id.to_s,
      callback_url: Rails.configuration.x.psp_callback_url,
      idempotency_key: "escrow-#{escrow.id}"
    )
    escrow.update!(psp_payment_id: payment.id)
    true
  end
end
