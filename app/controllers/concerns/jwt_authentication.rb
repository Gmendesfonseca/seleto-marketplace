# Verifies the Bearer access token issued by the identity service.
# Only HS256 is accepted and the payload must carry typ=access.
module JwtAuthentication
  extend ActiveSupport::Concern

  ALGORITHM = "HS256".freeze

  included do
    before_action :authenticate!
  end

  private

  def authenticate!
    claims = decode_access_token
    return render_unauthorized unless claims

    @jwt_claims = claims
  end

  def decode_access_token
    token = bearer_token
    return if token.blank?

    claims, = JWT.decode(token, Rails.configuration.x.jwt_secret, true,
                         algorithm: ALGORITHM, required_claims: %w[exp])
    claims if claims["typ"] == "access" && claims["sub"].present? && claims["profileId"].present?
  rescue JWT::DecodeError
    nil
  end

  def bearer_token
    scheme, token = request.authorization.to_s.split(" ", 2)
    token if scheme == "Bearer"
  end

  def render_unauthorized
    render json: { error: "unauthorized" }, status: :unauthorized
  end

  def current_sub
    @jwt_claims["sub"]
  end

  def current_profile_id
    @jwt_claims["profileId"]
  end

  # Present only for company users; candidates carry a null companyId.
  def current_company_id
    @jwt_claims["companyId"].presence
  end

  def company_user?
    current_company_id.present?
  end

  def candidate?
    !company_user?
  end
end
