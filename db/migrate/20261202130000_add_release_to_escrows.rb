class AddReleaseToEscrows < ActiveRecord::Migration[8.1]
  def change
    add_column :escrows, :released_at, :datetime

    remove_check_constraint :escrows, "status IN ('pending', 'funded')", name: "escrows_status_known"
    add_check_constraint :escrows, "status IN ('pending', 'funded', 'released')", name: "escrows_status_known"

    remove_check_constraint :escrows, "(status = 'funded') = (funded_at IS NOT NULL)", name: "escrows_funded_at_matches_status"
    add_check_constraint :escrows, "(status IN ('funded', 'released')) = (funded_at IS NOT NULL)", name: "escrows_funded_at_matches_status"
    add_check_constraint :escrows, "(status = 'released') = (released_at IS NOT NULL)", name: "escrows_released_at_matches_status"
  end
end
