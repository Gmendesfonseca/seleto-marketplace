class ApplicationController < ActionController::API
  include JwtAuthentication

  PAGE_SIZE = 100

  rescue_from ActiveRecord::RecordNotFound do
    render json: { error: "not_found" }, status: :not_found
  end

  private

  def current_company_gigs
    Gig.where(company_id: current_company_id)
  end

  # Keyset pages by id. The cursor is the last id of the previous page; a value that is not an integer is ignored.
  def newest_first(scope)
    before = cursor(:before)
    scope = scope.where(id: ...before) if before
    scope.order(id: :desc).limit(PAGE_SIZE)
  end

  def oldest_first(scope)
    after = cursor(:after)
    scope = scope.where.not(id: ..after) if after
    scope.order(:id).limit(PAGE_SIZE)
  end

  def cursor(name)
    Integer(params[name].to_s, 10, exception: false)
  end

  def require_company!
    render_forbidden unless company_user?
  end

  def require_candidate!
    render_forbidden unless candidate?
  end

  def render_forbidden
    render json: { error: "forbidden" }, status: :forbidden
  end
end
