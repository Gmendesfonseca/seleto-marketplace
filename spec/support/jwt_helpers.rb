require "jwt"

module JwtHelpers
  SECRET = "spec-jwt-secret".freeze

  def token_for(sub: "user-1", profile_id: "profile-1", company_id: nil, typ: "access",
                secret: SECRET, algorithm: "HS256", exp: 1.hour.from_now.to_i)
    payload = { sub: sub, profileId: profile_id, companyId: company_id, exp: exp }
    payload[:typ] = typ if typ
    payload.delete(:exp) unless exp
    JWT.encode(payload, secret, algorithm)
  end

  def bearer(token)
    { "Authorization" => "Bearer #{token}" }
  end

  # Company users carry companyId (equal to profileId); candidates carry companyId null.
  def company_headers(company_id: "company-a", **options)
    bearer(token_for(sub: "user-#{company_id}", profile_id: company_id, company_id: company_id, **options))
  end

  def candidate_headers(profile_id: "person-1", **options)
    bearer(token_for(sub: "user-#{profile_id}", profile_id: profile_id, company_id: nil, **options))
  end
end

RSpec.configure { |config| config.include JwtHelpers }
