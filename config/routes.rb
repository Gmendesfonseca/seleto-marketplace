Rails.application.routes.draw do
  get "health", to: "health#show"
  post "webhooks/psp", to: "webhooks#psp"

  get "bids/mine", to: "bids#mine"

  resources :gigs, only: %i[index create] do
    resource :balances, only: :show

    resource :escrow, only: :show do
      post :fund
      post :release
      post :dispute
      post :refund
      post :payout
    end

    resources :bids, only: %i[index create] do
      post :accept, on: :member
    end
  end
end
