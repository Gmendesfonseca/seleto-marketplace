secret = ENV["JWT_SECRET"].presence
raise "JWT_SECRET is required to verify access tokens" if secret.nil? && !Rails.env.test?

Rails.configuration.x.jwt_secret = secret
