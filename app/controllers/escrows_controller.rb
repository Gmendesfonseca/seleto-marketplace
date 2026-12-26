# Money moves only by decision of the party that gives it up: the company releases, the accepted candidate
# refunds and collects the payout, and either of them can open a dispute.
class EscrowsController < ApplicationController
  before_action :require_company!, only: %i[fund release]
  before_action :require_candidate!, only: %i[refund payout]

  rescue_from PspClient::Error do
    render json: { error: "psp_unavailable" }, status: :bad_gateway
  end

  rescue_from Escrow::Conflict do |conflict|
    render json: { error: conflict.code }, status: :conflict
  end

  rescue_from ActiveRecord::RecordInvalid do |invalid|
    render json: { errors: invalid.record.errors.to_hash }, status: :unprocessable_content
  end

  def show
    # A candidate who was not accepted is refused without learning whether the gig exists.
    return render_forbidden if candidate? && !accepted_candidate?(params[:gig_id])

    escrow = find_escrow
    render json: EscrowSerializer.call(escrow) if escrow
  end

  def fund
    request_from_psp(EscrowFunding)
  end

  # A second release answers 409 rather than 200: the money moved once, and a retry should learn that
  # it was already released instead of looking like a fresh success.
  def release
    escrow = find_escrow
    return unless escrow

    escrow.release_and_record!
    render json: EscrowSerializer.call(escrow)
  end

  def dispute
    escrow = find_escrow
    return unless escrow

    escrow.dispute!(reason: params.permit(:reason)[:reason], opener: company_user? ? "company" : "candidate")
    render json: EscrowSerializer.call(escrow)
  end

  def refund
    request_from_psp(EscrowRefund)
  end

  def payout
    request_from_psp(EscrowPayout)
  end

  private

  # 201 when the PSP was asked now, 200 when it had already answered.
  def request_from_psp(operation)
    escrow = find_escrow
    return unless escrow

    requested = operation.request(escrow)

    render json: EscrowSerializer.call(escrow.reload), status: requested ? :created : :ok
  end

  def find_escrow
    escrow = party_gig.escrow
    render json: { error: "gig_not_awarded" }, status: :conflict unless escrow
    escrow
  end

  # The gig as seen by one of its two parties; 404 for anyone else.
  def party_gig
    return current_company_gigs.find(params[:gig_id]) if company_user?

    gig = Gig.find(params[:gig_id])
    raise ActiveRecord::RecordNotFound unless accepted_candidate?(gig.id)

    gig
  end

  def accepted_candidate?(gig_id)
    Bid.accepted.exists?(gig_id: gig_id, profile_id: current_profile_id)
  end
end
