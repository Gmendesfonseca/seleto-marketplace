class BalancesController < ApplicationController
  rescue_from LedgerClient::Error do
    render json: { error: "ledger_unavailable" }, status: :bad_gateway
  end

  def show
    gig = Gig.find(params[:gig_id])
    accepted_bid = gig.bids.find_by(status: "accepted")
    raise ActiveRecord::RecordNotFound unless visible?(gig, accepted_bid)
    return render json: { error: "gig_not_awarded" }, status: :conflict unless accepted_bid && gig.escrow

    escrow_account = "escrow:#{gig.id}"
    payable_account = "candidate_payable:#{accepted_bid.profile_id}"
    render json: {
      escrow: { account: escrow_account, balance_cents: LedgerClient.balance(escrow_account) },
      candidate_payable: { account: payable_account, balance_cents: LedgerClient.balance(payable_account) }
    }
  end

  private

  def visible?(gig, accepted_bid)
    if company_user?
      gig.company_id == current_company_id
    else
      accepted_bid&.profile_id == current_profile_id
    end
  end
end
