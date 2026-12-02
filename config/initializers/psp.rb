webhook_secret = ENV["PSP_WEBHOOK_SECRET"].presence
raise "PSP_WEBHOOK_SECRET is required to verify payment webhooks" if webhook_secret.nil? && !Rails.env.test?

Rails.configuration.x.psp_url = ENV.fetch("PSP_URL", "http://localhost:4000")
Rails.configuration.x.psp_callback_url = ENV.fetch("PSP_CALLBACK_URL", "http://localhost:3000/webhooks/psp")
Rails.configuration.x.psp_webhook_secret = webhook_secret
