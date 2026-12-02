Rails.configuration.x.psp_url = ENV.fetch("PSP_URL", "http://localhost:4000")
Rails.configuration.x.psp_callback_url = ENV.fetch("PSP_CALLBACK_URL", "http://localhost:3000/webhooks/psp")
