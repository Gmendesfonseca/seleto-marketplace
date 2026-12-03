class BidsController < ApplicationController
  before_action :require_candidate!, only: %i[create mine]
  before_action :require_company!, only: %i[index accept]

  def index
    gig = Gig.where(company_id: current_company_id).find(params[:gig_id])
    render json: gig.bids.order(:id).map { |bid| BidSerializer.call(bid) }
  end

  def mine
    bids = Bid.where(profile_id: current_profile_id).includes(:gig).order(id: :desc)
    render json: bids.map { |bid| BidSerializer.call(bid).merge(gig: bid.gig.slice(:id, :title, :status)) }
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

  def accept
    gig = Gig.where(company_id: current_company_id).find(params[:gig_id])

    Gig.transaction do
      # Row lock: of two concurrent accepts, the second waits and then sees the gig awarded.
      gig.lock!

      if gig.open?
        bid = gig.bids.find(params[:id])
        award(gig, bid)
        render json: { gig: GigSerializer.call(gig), bid: BidSerializer.call(bid) }
      else
        render json: { error: "gig_already_awarded" }, status: :conflict
      end
    end
  end

  private

  def award(gig, bid)
    gig.bids.where.not(id: bid.id).update_all(status: "rejected", updated_at: Time.current)
    bid.update!(status: "accepted")
    gig.update!(status: "awarded")
    gig.create_escrow!(amount_cents: bid.amount_cents, currency: gig.currency)
  end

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
