module GigSerializer
  def self.call(gig)
    gig.slice(:id, :company_id, :title, :description, :budget_cents, :currency, :status, :created_at)
  end
end
