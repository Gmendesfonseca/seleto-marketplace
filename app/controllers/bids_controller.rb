class BidsController < ApplicationController
  before_action :require_candidate!, only: :create
  before_action :require_company!, only: :index

  def index
    gig = Gig.where(company_id: current_company_id).find(params[:gig_id])
    render json: gig.bids.order(:id).map { |bid| BidSerializer.call(bid) }
  end

  def create
    Gig.transaction do
      # Row lock: an accept running at the same time cannot interleave with this bid.
      gig = Gig.lock.find(params[:gig_id])

      if current_profile_id == gig.company_id
        render_forbidden
      elsif !gig.open?
        render json: { error: "gig_not_open" }, status: :conflict
      else
        save_bid(gig.bids.build(bid_params.merge(profile_id: current_profile_id)))
      end
    end
  end

  private

  def save_bid(bid)
    if bid.save
      render json: BidSerializer.call(bid), status: :created
    else
      render json: { errors: bid.errors.to_hash }, status: :unprocessable_content
    end
  end

  def bid_params
    params.permit(:amount_cents, :message)
  end
end
