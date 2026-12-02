Rails.application.routes.draw do
  get "health", to: "health#show"
  post "webhooks/psp", to: "webhooks#psp"

  resources :gigs, only: %i[index create] do
    resource :escrow, only: :show do
      post :fund
      post :release
    end

    resources :bids, only: %i[index create] do
      post :accept, on: :member
    end
  end
end
