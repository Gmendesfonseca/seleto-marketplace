class BidsController < ApplicationController
  before_action :require_candidate!, only: %i[create mine]
  before_action :require_company!, only: %i[index accept]

  def index
    gig = current_company_gigs.find(params[:gig_id])
    render json: oldest_first(gig.bids).map { |bid| BidSerializer.call(bid) }
  end

  def mine
    bids = newest_first(Bid.where(profile_id: current_profile_id).includes(:gig))
    render json: bids.map { |bid| BidSerializer.call(bid).merge(gig: bid.gig.slice(:id, :title, :status)) }
  end

  def create
    bid = Gig.find(params[:gig_id]).place_bid(current_profile_id, bid_params)

    if bid.persisted?
      render json: BidSerializer.call(bid), status: :created
    else
      render json: { errors: bid.errors.to_hash }, status: :unprocessable_content
    end
  rescue Gig::OwnGig
    render_forbidden
  rescue Gig::NotOpen
    render json: { error: "gig_not_open" }, status: :conflict
  end

  def accept
    gig = current_company_gigs.find(params[:gig_id])
    bid = gig.award!(params[:id])
    render json: { gig: GigSerializer.call(gig), bid: BidSerializer.call(bid) }
  rescue Gig::NotOpen
    render json: { error: "gig_already_awarded" }, status: :conflict
  end

  private

  def bid_params
    params.permit(:amount_cents, :message)
  end
end
