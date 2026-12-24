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

    requested = EscrowFunding.request(escrow)

    render json: EscrowSerializer.call(escrow.reload), status: requested ? :created : :ok
  end

  # A second release answers 409 rather than 200: the money moved once, and a retry should learn that
  # it was already released instead of looking like a fresh success.
  def release
    escrow = find_escrow
    return unless escrow

    escrow.release_and_record!
    render json: EscrowSerializer.call(escrow)
  rescue Escrow::AlreadyReleased
    render json: { error: "already_released" }, status: :conflict
  rescue Escrow::NotFunded
    render json: { error: "escrow_not_funded" }, status: :conflict
  end

  private

  def find_escrow
    gig = current_company_gigs.find(params[:gig_id])
    escrow = gig.escrow
    render json: { error: "gig_not_awarded" }, status: :conflict unless escrow
    escrow
  end
end
