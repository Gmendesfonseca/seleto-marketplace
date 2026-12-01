class ApplicationController < ActionController::API
  include JwtAuthentication

  rescue_from ActiveRecord::RecordNotFound do
    render json: { error: "not_found" }, status: :not_found
  end

  private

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
