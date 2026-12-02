Rails.application.routes.draw do
  get "health", to: "health#show"

  resources :gigs, only: %i[index create] do
    resource :escrow, only: :show do
      post :fund
    end

    resources :bids, only: %i[index create] do
      post :accept, on: :member
    end
  end
end
