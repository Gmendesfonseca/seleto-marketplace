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

ActiveRecord::Schema[8.1].define(version: 2026_12_02_140000) do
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
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'accepted'::character varying, 'rejected'::character varying]::text[])", name: "bids_status_known"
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
    t.index ["gig_id"], name: "index_escrows_on_gig_id", unique: true
    t.index ["psp_payment_id"], name: "index_escrows_on_psp_payment_id", unique: true
    t.check_constraint "(status::text = 'released'::text) = (released_at IS NOT NULL)", name: "escrows_released_at_matches_status"
    t.check_constraint "(status::text = ANY (ARRAY['funded'::character varying, 'released'::character varying]::text[])) = (funded_at IS NOT NULL)", name: "escrows_funded_at_matches_status"
    t.check_constraint "amount_cents > 0", name: "escrows_amount_cents_positive"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'funded'::character varying, 'released'::character varying]::text[])", name: "escrows_status_known"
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
    t.check_constraint "event_type::text = ANY (ARRAY['escrow.funded'::character varying, 'escrow.released'::character varying]::text[])", name: "outbox_events_event_type_known"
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
    t.check_constraint "status::text = ANY (ARRAY['processed'::character varying, 'rejected'::character varying, 'ignored'::character varying]::text[])", name: "processed_webhook_events_status_known"
  end

  add_foreign_key "bids", "gigs"
  add_foreign_key "escrows", "gigs"
end
