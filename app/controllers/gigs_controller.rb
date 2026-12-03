class GigsController < ApplicationController
  before_action :require_company!, only: :create

  def index
    return render_forbidden if mine? && !company_user?

    gigs = mine? ? Gig.where(company_id: current_company_id) : Gig.open_gigs
    gigs = gigs.order(id: :desc)
    render json: gigs.map { |gig| GigSerializer.call(gig) }
  end

  def create
    gig = Gig.new(gig_params.merge(company_id: current_company_id))

    if gig.save
      render json: GigSerializer.call(gig), status: :created
    else
      render json: { errors: gig.errors.to_hash }, status: :unprocessable_content
    end
  end

  private

  def mine?
    params[:mine] == "true"
  end

  def gig_params
    params.permit(:title, :description, :budget_cents, :currency)
  end
end
