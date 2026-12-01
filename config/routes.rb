Rails.application.routes.draw do
  get "health", to: "health#show"

  resources :gigs, only: %i[index create] do
    resources :bids, only: %i[index create] do
      post :accept, on: :member
    end
  end
end
