module MoneyHelpers
  # A gig owned by company-a with person-1's bid accepted and its escrow in the given state.
  def create_escrow(status = "funded")
    gig = create_gig(company_id: "company-a", status: "awarded")
    create_bid(gig, profile_id: "person-1", status: "accepted")
    escrow = Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL", psp_payment_id: "pay_#{gig.id}")
    escrow.mark_funded! unless status == "pending"
    case status
    when "disputed" then escrow.dispute!(reason: "Not delivered", opener: "company")
    when "released" then escrow.release_and_record!
    when "refunding" then escrow.with_lock { escrow.begin_refund! }
    when "refunded" then settle_refund(escrow)
    end
    escrow.reload
  end

  def post_webhook(type:, data:, id: "evt_1", session: self)
    body = { id: id, type: type, data: data }.to_json
    timestamp = Time.current.to_i
    signature = PspSignature.sign(Rails.configuration.x.psp_webhook_secret, timestamp, body)
    session.post "/webhooks/psp", params: body, headers: {
      "Content-Type" => "application/json", "Psp-Signature" => "t=#{timestamp},v1=#{signature}"
    }
  end

  private

  def settle_refund(escrow)
    escrow.with_lock { escrow.begin_refund! }
    escrow.mark_refunded!("re_#{escrow.id}")
  end
end

RSpec.configure { |config| config.include MoneyHelpers }
