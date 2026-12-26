# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_25_100200) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "bids", force: :cascade do |t|
    t.bigint "gig_id", null: false
    t.string "profile_id", null: false
    t.integer "amount_cents", null: false
    t.text "message"
    t.string "status", default: "pending", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["gig_id", "profile_id"], name: "index_bids_on_gig_id_and_profile_id", unique: true
    t.index ["gig_id"], name: "index_bids_on_gig_id"
    t.check_constraint "amount_cents > 0", name: "bids_amount_cents_positive"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying::text, 'accepted'::character varying::text, 'rejected'::character varying::text])", name: "bids_status_known"
  end

  create_table "escrows", force: :cascade do |t|
    t.bigint "gig_id", null: false
    t.integer "amount_cents", null: false
    t.string "currency", null: false
    t.string "status", default: "pending", null: false
    t.string "psp_payment_id"
    t.datetime "funded_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "psp_idempotency_key"
    t.datetime "funding_requested_at"
    t.datetime "released_at"
    t.datetime "disputed_at"
    t.text "dispute_reason"
    t.string "disputed_by"
    t.datetime "refund_requested_at"
    t.string "refund_idempotency_key"
    t.string "psp_refund_id"
    t.datetime "refunded_at"
    t.index ["gig_id"], name: "index_escrows_on_gig_id", unique: true
    t.index ["psp_payment_id"], name: "index_escrows_on_psp_payment_id", unique: true
    t.index ["psp_refund_id"], name: "index_escrows_on_psp_refund_id", unique: true
    t.check_constraint "(status::text <> 'pending'::text) = (funded_at IS NOT NULL)", name: "escrows_funded_at_matches_status"
    t.check_constraint "(status::text = 'refunded'::text) = (refunded_at IS NOT NULL)", name: "escrows_refunded_at_matches_status"
    t.check_constraint "(status::text = 'released'::text) = (released_at IS NOT NULL)", name: "escrows_released_at_matches_status"
    t.check_constraint "(status::text = ANY (ARRAY['refunding'::character varying, 'refunded'::character varying]::text[])) = (refund_idempotency_key IS NOT NULL)", name: "escrows_refund_key_matches_status"
    t.check_constraint "(status::text = ANY (ARRAY['refunding'::character varying, 'refunded'::character varying]::text[])) = (refund_requested_at IS NOT NULL)", name: "escrows_refund_requested_at_matches_status"
    t.check_constraint "amount_cents > 0", name: "escrows_amount_cents_positive"
    t.check_constraint "char_length(btrim(dispute_reason)) > 0 AND char_length(dispute_reason) <= 1000", name: "escrows_dispute_reason_length"
    t.check_constraint "disputed_at IS NULL OR (status::text = ANY (ARRAY['disputed'::character varying, 'released'::character varying, 'refunding'::character varying, 'refunded'::character varying]::text[]))", name: "escrows_dispute_matches_status"
    t.check_constraint "disputed_by::text = ANY (ARRAY['company'::character varying, 'candidate'::character varying]::text[])", name: "escrows_disputed_by_known"
    t.check_constraint "num_nonnulls(disputed_at, dispute_reason, disputed_by) = ANY (ARRAY[0, 3])", name: "escrows_dispute_complete"
    t.check_constraint "psp_refund_id IS NULL OR (status::text = ANY (ARRAY['refunding'::character varying, 'refunded'::character varying]::text[]))", name: "escrows_psp_refund_id_matches_status"
    t.check_constraint "status::text <> 'disputed'::text OR disputed_at IS NOT NULL", name: "escrows_disputed_has_dispute"
    t.check_constraint "status::text <> 'refunded'::text OR psp_refund_id IS NOT NULL", name: "escrows_refunded_has_psp_refund_id"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'funded'::character varying, 'released'::character varying, 'disputed'::character varying, 'refunding'::character varying, 'refunded'::character varying]::text[])", name: "escrows_status_known"
  end

  create_table "gigs", force: :cascade do |t|
    t.string "company_id", null: false
    t.string "title", null: false
    t.text "description", null: false
    t.integer "budget_cents", null: false
    t.string "currency", default: "BRL", null: false
    t.string "status", default: "open", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["company_id"], name: "index_gigs_on_company_id"
    t.index ["status"], name: "index_gigs_on_status"
    t.check_constraint "budget_cents > 0", name: "gigs_budget_cents_positive"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying::text, 'awarded'::character varying::text])", name: "gigs_status_known"
  end

  create_table "outbox_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "event_type", null: false
    t.jsonb "payload", null: false
    t.datetime "occurred_at", null: false
    t.datetime "published_at"
    t.integer "attempts", default: 0, null: false
    t.text "last_error"
    t.datetime "next_attempt_at", default: -> { "now()" }, null: false
    t.index ["next_attempt_at"], name: "index_outbox_events_unpublished", where: "(published_at IS NULL)"
    t.check_constraint "event_type::text = ANY (ARRAY['escrow.funded'::character varying, 'escrow.released'::character varying, 'escrow.refunded'::character varying, 'payout.paid'::character varying]::text[])", name: "outbox_events_event_type_known"
  end

  create_table "payouts", force: :cascade do |t|
    t.bigint "escrow_id", null: false
    t.integer "amount_cents", null: false
    t.string "currency", null: false
    t.string "status", default: "pending", null: false
    t.string "psp_idempotency_key", null: false
    t.string "psp_payout_id"
    t.datetime "requested_at", null: false
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["escrow_id"], name: "index_payouts_on_escrow_id", unique: true
    t.index ["psp_payout_id"], name: "index_payouts_on_psp_payout_id", unique: true
    t.check_constraint "(status::text = 'paid'::text) = (paid_at IS NOT NULL)", name: "payouts_paid_at_matches_status"
    t.check_constraint "amount_cents > 0", name: "payouts_amount_cents_positive"
    t.check_constraint "status::text <> 'paid'::text OR psp_payout_id IS NOT NULL", name: "payouts_paid_has_psp_payout_id"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'paid'::character varying]::text[])", name: "payouts_status_known"
  end

  create_table "processed_webhook_events", force: :cascade do |t|
    t.string "event_id", null: false
    t.string "event_type", null: false
    t.string "psp_payment_id"
    t.string "status", null: false
    t.string "detail"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id"], name: "index_processed_webhook_events_on_event_id", unique: true
    t.check_constraint "status::text = ANY (ARRAY['processed'::character varying::text, 'rejected'::character varying::text, 'ignored'::character varying::text])", name: "processed_webhook_events_status_known"
  end

  add_foreign_key "bids", "gigs"
  add_foreign_key "escrows", "gigs"
  add_foreign_key "payouts", "escrows"
end
