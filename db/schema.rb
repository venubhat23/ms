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

ActiveRecord::Schema[8.0].define(version: 2026_11_22_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "affiliate_wallet_transactions", force: :cascade do |t|
    t.bigint "affiliate_wallet_id", null: false
    t.string "transaction_type", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.decimal "balance_after", precision: 10, scale: 2, null: false
    t.string "description"
    t.string "reference_number"
    t.bigint "booking_id"
    t.json "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["affiliate_wallet_id"], name: "index_affiliate_wallet_transactions_on_affiliate_wallet_id"
    t.index ["booking_id"], name: "index_affiliate_wallet_transactions_on_booking_id"
    t.index ["reference_number"], name: "index_affiliate_wallet_transactions_on_reference_number", unique: true
  end

  create_table "affiliate_wallets", force: :cascade do |t|
    t.bigint "affiliate_id", null: false
    t.decimal "balance", precision: 10, scale: 2, default: "0.0", null: false
    t.boolean "status", default: true
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["affiliate_id"], name: "index_affiliate_wallets_on_affiliate_id", unique: true
  end

  create_table "affiliate_withdrawal_requests", force: :cascade do |t|
    t.bigint "affiliate_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "status", default: "pending", null: false
    t.datetime "requested_at"
    t.datetime "approved_at"
    t.bigint "approved_by_user_id"
    t.datetime "paid_at"
    t.string "payment_reference"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["affiliate_id"], name: "index_affiliate_withdrawal_requests_on_affiliate_id"
    t.index ["approved_by_user_id"], name: "index_affiliate_withdrawal_requests_on_approved_by_user_id"
    t.index ["created_at"], name: "index_affiliate_withdrawal_requests_on_created_at"
    t.index ["status"], name: "index_affiliate_withdrawal_requests_on_status"
  end

  create_table "affiliates", force: :cascade do |t|
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "email"
    t.string "mobile"
    t.text "address"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.string "pan_no"
    t.string "gst_no"
    t.decimal "commission_percentage", precision: 5, scale: 2
    t.string "bank_name"
    t.string "account_no"
    t.string "ifsc_code"
    t.string "account_holder_name"
    t.string "account_type"
    t.string "upi_id"
    t.boolean "status", default: true
    t.text "notes"
    t.string "auto_generated_password"
    t.date "joining_date"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "company_name"
    t.string "username"
    t.string "affiliate_code"
    t.index ["affiliate_code"], name: "index_affiliates_on_affiliate_code", unique: true
    t.index ["email"], name: "index_affiliates_on_email", unique: true
    t.index ["mobile"], name: "index_affiliates_on_mobile", unique: true
    t.index ["status"], name: "index_affiliates_on_status"
  end

  create_table "banners", force: :cascade do |t|
    t.string "title"
    t.text "description"
    t.string "redirect_link"
    t.date "display_start_date"
    t.date "display_end_date"
    t.string "display_location"
    t.boolean "status", default: true
    t.integer "display_order", default: 0
    t.string "image"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "image_url"
    t.string "r2_image_url"
    t.index ["display_location"], name: "index_banners_on_display_location"
    t.index ["display_order"], name: "index_banners_on_display_order"
    t.index ["display_start_date", "display_end_date"], name: "index_banners_on_display_start_date_and_display_end_date"
    t.index ["status"], name: "index_banners_on_status"
  end

  create_table "booking_discounts", force: :cascade do |t|
    t.bigint "booking_id", null: false
    t.string "source", null: false
    t.string "discount_type", null: false
    t.decimal "value", precision: 10, scale: 2, default: "0.0", null: false
    t.decimal "computed_amount", precision: 10, scale: 2, default: "0.0", null: false
    t.bigint "coupon_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["booking_id", "source"], name: "index_booking_discounts_on_booking_and_source", unique: true
    t.index ["booking_id"], name: "index_booking_discounts_on_booking_id"
    t.index ["coupon_id"], name: "index_booking_discounts_on_coupon_id"
  end

  create_table "booking_invoices", force: :cascade do |t|
    t.bigint "booking_id", null: false
    t.bigint "customer_id"
    t.string "invoice_number"
    t.datetime "invoice_date"
    t.datetime "due_date"
    t.decimal "subtotal", precision: 10, scale: 2
    t.decimal "tax_amount", precision: 10, scale: 2
    t.decimal "discount_amount", precision: 10, scale: 2
    t.decimal "total_amount", precision: 10, scale: 2
    t.integer "payment_status"
    t.integer "status"
    t.text "notes"
    t.text "invoice_items"
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "share_token"
    t.index ["booking_id"], name: "index_booking_invoices_on_booking_id"
    t.index ["customer_id"], name: "index_booking_invoices_on_customer_id"
    t.index ["invoice_date"], name: "index_booking_invoices_on_invoice_date"
    t.index ["invoice_number"], name: "index_booking_invoices_on_invoice_number", unique: true
    t.index ["payment_status"], name: "index_booking_invoices_on_payment_status"
    t.index ["share_token"], name: "index_booking_invoices_on_share_token", unique: true
    t.index ["status"], name: "index_booking_invoices_on_status"
  end

  create_table "booking_items", force: :cascade do |t|
    t.integer "booking_id"
    t.integer "product_id"
    t.decimal "quantity", precision: 8, scale: 2
    t.decimal "price"
    t.decimal "total"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "product_variant_id"
    t.index ["booking_id"], name: "index_booking_items_on_booking_id"
    t.index ["product_id"], name: "index_booking_items_on_product_id"
    t.index ["product_variant_id"], name: "index_booking_items_on_product_variant_id"
  end

  create_table "booking_schedules", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.bigint "product_id", null: false
    t.string "schedule_type"
    t.string "frequency"
    t.date "start_date"
    t.date "end_date"
    t.integer "quantity"
    t.time "delivery_time"
    t.text "delivery_address"
    t.string "pincode"
    t.decimal "latitude"
    t.decimal "longitude"
    t.string "status"
    t.date "next_booking_date"
    t.integer "total_bookings_generated"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_booking_schedules_on_customer_id"
    t.index ["product_id"], name: "index_booking_schedules_on_product_id"
  end

  create_table "bookings", force: :cascade do |t|
    t.integer "customer_id"
    t.integer "user_id"
    t.string "booking_number"
    t.datetime "booking_date"
    t.string "status"
    t.string "payment_method"
    t.string "payment_status"
    t.decimal "subtotal"
    t.decimal "tax_amount"
    t.decimal "discount_amount"
    t.decimal "total_amount"
    t.text "notes"
    t.text "booking_items"
    t.string "customer_name"
    t.string "customer_email"
    t.string "customer_phone"
    t.text "delivery_address"
    t.boolean "invoice_generated"
    t.string "invoice_number"
    t.decimal "cash_received"
    t.decimal "change_amount"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "booking_schedule_id"
    t.string "stage"
    t.string "courier_service"
    t.string "tracking_number"
    t.decimal "shipping_charges", precision: 10, scale: 2
    t.date "expected_delivery_date"
    t.string "delivery_person"
    t.string "delivery_contact"
    t.string "delivered_to"
    t.datetime "delivery_time"
    t.integer "customer_satisfaction"
    t.string "processing_team"
    t.datetime "expected_completion_time"
    t.string "estimated_processing_time"
    t.string "estimated_delivery_time"
    t.decimal "package_weight", precision: 8, scale: 2
    t.string "package_dimensions"
    t.string "quality_status"
    t.string "cancellation_reason"
    t.string "return_reason"
    t.string "return_condition"
    t.decimal "refund_amount", precision: 10, scale: 2
    t.string "refund_method"
    t.text "transition_notes"
    t.text "stage_history"
    t.datetime "stage_updated_at"
    t.integer "stage_updated_by"
    t.bigint "store_id"
    t.integer "subscription_id"
    t.boolean "is_subscription"
    t.decimal "final_amount_after_discount"
    t.bigint "delivery_person_id"
    t.bigint "franchise_id"
    t.boolean "quick_invoice", default: false
    t.string "booked_by", default: "admin"
    t.text "selected_shop_address"
    t.text "delivery_store"
    t.string "cashfree_order_id"
    t.string "payment_session_id"
    t.string "cashfree_payment_id"
    t.string "razorpay_order_id"
    t.string "razorpay_payment_id"
    t.string "customer_gstin"
    t.text "gateway_response"
    t.string "payment_gateway", default: "cash"
    t.datetime "payment_initiated_at"
    t.datetime "payment_completed_at"
    t.boolean "is_b2b", default: false, null: false
    t.bigint "affiliate_id"
    t.integer "booking_items_count", default: 0, null: false
    t.datetime "affiliate_commission_credited_at"
    t.string "franchise_discount_type"
    t.decimal "franchise_discount_value", precision: 10, scale: 2
    t.decimal "franchise_discount_amount", precision: 10, scale: 2, default: "0.0"
    t.datetime "wholesale_stock_credited_at"
    t.string "delivery_mode", default: "delivery_person"
    t.bigint "delivery_franchise_id"
    t.decimal "franchise_commission_amount", precision: 10, scale: 2, default: "0.0"
    t.datetime "franchise_commission_credited_at"
    t.decimal "wallet_amount_used", precision: 10, scale: 2, default: "0.0"
    t.bigint "wallet_transaction_id"
    t.bigint "coupon_id"
    t.string "coupon_code"
    t.decimal "coupon_discount_amount", precision: 10, scale: 2, default: "0.0"
    t.datetime "stock_allocated_at"
    t.boolean "is_pre_booking", default: false
    t.index ["affiliate_id"], name: "index_bookings_on_affiliate_id"
    t.index ["booked_by"], name: "index_bookings_on_booked_by"
    t.index ["booking_date"], name: "index_bookings_on_booking_date"
    t.index ["booking_number"], name: "index_bookings_on_booking_number", unique: true
    t.index ["booking_schedule_id"], name: "index_bookings_on_booking_schedule_id"
    t.index ["cashfree_order_id"], name: "index_bookings_on_cashfree_order_id"
    t.index ["cashfree_payment_id"], name: "index_bookings_on_cashfree_payment_id"
    t.index ["razorpay_order_id"], name: "index_bookings_on_razorpay_order_id"
    t.index ["razorpay_payment_id"], name: "index_bookings_on_razorpay_payment_id"
    t.index ["coupon_id"], name: "index_bookings_on_coupon_id"
    t.index ["courier_service"], name: "index_bookings_on_courier_service"
    t.index ["created_at"], name: "index_bookings_on_created_at"
    t.index ["customer_id"], name: "index_bookings_on_customer_id"
    t.index ["delivery_franchise_id"], name: "index_bookings_on_delivery_franchise_id"
    t.index ["delivery_person_id"], name: "index_bookings_on_delivery_person_id"
    t.index ["delivery_time"], name: "index_bookings_on_delivery_time"
    t.index ["expected_delivery_date"], name: "index_bookings_on_expected_delivery_date"
    t.index ["franchise_id"], name: "index_bookings_on_franchise_id"
    t.index ["invoice_number"], name: "index_bookings_on_invoice_number"
    t.index ["is_b2b"], name: "index_bookings_on_is_b2b"
    t.index ["payment_gateway"], name: "index_bookings_on_payment_gateway"
    t.index ["payment_status"], name: "index_bookings_on_payment_status"
    t.index ["stage_updated_at"], name: "index_bookings_on_stage_updated_at"
    t.index ["stage_updated_by"], name: "index_bookings_on_stage_updated_by"
    t.index ["status"], name: "index_bookings_on_status"
    t.index ["store_id", "created_at"], name: "index_bookings_on_store_id_and_created_at"
    t.index ["store_id"], name: "index_bookings_on_store_id"
    t.index ["tracking_number"], name: "index_bookings_on_tracking_number"
    t.index ["user_id"], name: "index_bookings_on_user_id"
    t.index ["wallet_transaction_id"], name: "index_bookings_on_wallet_transaction_id"
    t.index ["customer_id", "created_at"], name: "index_bookings_on_customer_id_and_created_at"
  end

  create_table "cash_deposits", force: :cascade do |t|
    t.bigint "store_id"
    t.decimal "amount", precision: 12, scale: 2, null: false
    t.date "deposited_on", null: false
    t.string "bank_name"
    t.string "reference_number"
    t.text "notes"
    t.bigint "created_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_cash_deposits_on_created_by_id"
    t.index ["deposited_on"], name: "index_cash_deposits_on_deposited_on"
    t.index ["store_id"], name: "index_cash_deposits_on_store_id"
  end

  create_table "categories", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.string "image"
    t.boolean "status", default: true
    t.integer "display_order", default: 0
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "image_backup_url"
    t.index ["display_order"], name: "index_categories_on_display_order"
    t.index ["status"], name: "index_categories_on_status"
  end

  create_table "client_requests", force: :cascade do |t|
    t.string "title"
    t.text "description"
    t.string "status", default: "pending"
    t.string "priority", default: "medium"
    t.bigint "customer_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "stage", default: "new"
    t.datetime "stage_updated_at"
    t.text "stage_history"
    t.integer "assignee_id"
    t.string "department"
    t.datetime "estimated_resolution_time"
    t.datetime "actual_resolution_time"
    t.string "name"
    t.string "email"
    t.string "phone_number"
    t.string "ticket_number"
    t.text "admin_response"
    t.integer "resolved_by_id"
    t.datetime "submitted_at"
    t.datetime "resolved_at"
    t.index ["assignee_id"], name: "index_client_requests_on_assignee_id"
    t.index ["customer_id"], name: "index_client_requests_on_customer_id"
    t.index ["department"], name: "index_client_requests_on_department"
    t.index ["estimated_resolution_time"], name: "index_client_requests_on_estimated_resolution_time"
    t.index ["priority"], name: "index_client_requests_on_priority"
    t.index ["resolved_by_id"], name: "index_client_requests_on_resolved_by_id"
    t.index ["stage"], name: "index_client_requests_on_stage"
    t.index ["status"], name: "index_client_requests_on_status"
    t.index ["submitted_at"], name: "index_client_requests_on_submitted_at"
    t.index ["ticket_number"], name: "index_client_requests_on_ticket_number", unique: true
  end

  create_table "coupons", force: :cascade do |t|
    t.string "code"
    t.text "description"
    t.string "discount_type"
    t.decimal "discount_value"
    t.decimal "minimum_amount"
    t.decimal "maximum_discount"
    t.integer "usage_limit"
    t.integer "used_count"
    t.datetime "valid_from"
    t.datetime "valid_until"
    t.boolean "status"
    t.text "applicable_products"
    t.text "applicable_categories"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_coupons_on_code", unique: true
    t.index ["status"], name: "index_coupons_on_status"
  end

  create_table "customer_addresses", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.string "name"
    t.string "mobile"
    t.string "address_type"
    t.text "address"
    t.string "landmark"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.decimal "latitude"
    t.decimal "longitude"
    t.boolean "is_default"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_customer_addresses_on_customer_id"
  end

  create_table "customer_formats", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.string "pattern"
    t.decimal "quantity"
    t.bigint "product_id", null: false
    t.bigint "delivery_person_id", null: false
    t.string "status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "days"
    t.index ["created_at"], name: "index_customer_formats_on_created_at"
    t.index ["customer_id"], name: "index_customer_formats_on_customer_id"
    t.index ["delivery_person_id"], name: "index_customer_formats_on_delivery_person_id"
    t.index ["pattern"], name: "index_customer_formats_on_pattern"
    t.index ["product_id"], name: "index_customer_formats_on_product_id"
    t.index ["status"], name: "index_customer_formats_on_status"
  end

  create_table "customer_wallets", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.decimal "balance", precision: 10, scale: 2, default: "0.0"
    t.boolean "status", default: true
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_customer_wallets_on_customer_id", unique: true
  end

  create_table "customers", force: :cascade do |t|
    t.string "first_name"
    t.string "last_name"
    t.string "email"
    t.string "mobile"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "longitude", precision: 10, scale: 8
    t.decimal "latitude", precision: 10, scale: 8
    t.string "whatsapp_number"
    t.string "auto_generated_password"
    t.datetime "location_obtained_at"
    t.decimal "location_accuracy", precision: 8, scale: 2
    t.string "password_digest"
    t.boolean "password_is_default", default: false, null: false
    t.string "middle_name"
    t.text "address"
    t.date "birth_date"
    t.string "gender"
    t.string "marital_status"
    t.string "pan_no"
    t.string "gst_no"
    t.string "company_name"
    t.string "occupation"
    t.decimal "annual_income"
    t.string "emergency_contact_name"
    t.string "emergency_contact_number"
    t.string "blood_group"
    t.string "nationality"
    t.string "preferred_language"
    t.text "notes"
    t.boolean "status", default: true, null: false
    t.boolean "is_registered_by_mobile"
    t.string "password_reset_token"
    t.datetime "password_reset_sent_at"
    t.string "location_link"
    t.bigint "referred_by_affiliate_id"
    t.index ["created_at"], name: "index_customers_on_created_at"
    t.index ["email"], name: "index_customers_on_email"
    t.index ["latitude", "longitude"], name: "index_customers_on_location"
    t.index ["mobile"], name: "index_customers_on_mobile"
    t.index ["referred_by_affiliate_id"], name: "index_customers_on_referred_by_affiliate_id"
    t.index ["status"], name: "index_customers_on_status"
    t.index ["whatsapp_number"], name: "index_customers_on_whatsapp_number"
  end

  create_table "delivery_charges", force: :cascade do |t|
    t.string "pincode", null: false
    t.string "area"
    t.decimal "charge_amount", precision: 10, scale: 2, default: "0.0"
    t.boolean "is_active", default: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "free_delivery_allowed", default: false, null: false
    t.decimal "min_order_for_free_delivery", precision: 10, scale: 2, default: "0.0"
    t.index ["is_active"], name: "index_delivery_charges_on_is_active"
    t.index ["pincode"], name: "index_delivery_charges_on_pincode", unique: true
  end

  create_table "delivery_people", force: :cascade do |t|
    t.string "first_name"
    t.string "last_name"
    t.string "email"
    t.string "mobile"
    t.string "vehicle_type"
    t.string "vehicle_number"
    t.string "license_number"
    t.text "address"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.string "emergency_contact_name"
    t.string "emergency_contact_mobile"
    t.date "joining_date"
    t.decimal "salary"
    t.boolean "status"
    t.string "profile_picture"
    t.string "bank_name"
    t.string "account_no"
    t.string "ifsc_code"
    t.string "account_holder_name"
    t.text "delivery_areas"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "password_digest"
    t.string "auto_generated_password"
    t.index ["city"], name: "index_delivery_people_on_city"
    t.index ["created_at"], name: "index_delivery_people_on_created_at"
    t.index ["email"], name: "index_delivery_people_on_email", unique: true
    t.index ["license_number"], name: "index_delivery_people_on_license_number", unique: true
    t.index ["mobile"], name: "index_delivery_people_on_mobile", unique: true
    t.index ["status"], name: "index_delivery_people_on_status"
    t.index ["vehicle_number"], name: "index_delivery_people_on_vehicle_number", unique: true
    t.index ["vehicle_type"], name: "index_delivery_people_on_vehicle_type"
  end

  create_table "delivery_rules", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.string "rule_type", null: false
    t.text "location_data"
    t.boolean "is_excluded", default: false
    t.integer "delivery_days"
    t.decimal "delivery_charge", precision: 8, scale: 2, default: "0.0"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["product_id"], name: "index_delivery_rules_on_product_id"
    t.index ["rule_type"], name: "index_delivery_rules_on_rule_type"
  end

  create_table "device_tokens", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.bigint "delivery_person_id", null: false
    t.string "token"
    t.string "device_type"
    t.boolean "active"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_device_tokens_on_customer_id"
    t.index ["delivery_person_id"], name: "index_device_tokens_on_delivery_person_id"
  end

  create_table "expenses", force: :cascade do |t|
    t.bigint "store_id", null: false
    t.bigint "created_by_id", null: false
    t.string "title", null: false
    t.text "description"
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "category", null: false
    t.date "expense_date", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["category"], name: "index_expenses_on_category"
    t.index ["created_by_id"], name: "index_expenses_on_created_by_id"
    t.index ["expense_date"], name: "index_expenses_on_expense_date"
    t.index ["store_id", "expense_date"], name: "index_expenses_on_store_id_and_expense_date"
    t.index ["store_id"], name: "index_expenses_on_store_id"
  end

  create_table "franchise_inventories", force: :cascade do |t|
    t.bigint "franchise_id", null: false
    t.bigint "product_id", null: false
    t.decimal "quantity", precision: 10, scale: 2, default: "0.0", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["franchise_id", "product_id"], name: "index_franchise_inventories_on_franchise_and_product", unique: true
    t.index ["product_id"], name: "index_franchise_inventories_on_product_id"
  end

  create_table "franchise_return_items", force: :cascade do |t|
    t.bigint "franchise_return_id", null: false
    t.bigint "product_id", null: false
    t.decimal "quantity", precision: 10, scale: 2, null: false
    t.decimal "unit_price", precision: 10, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["franchise_return_id"], name: "idx_franchise_return_items_return"
    t.index ["product_id"], name: "index_franchise_return_items_on_product_id"
  end

  create_table "franchise_returns", force: :cascade do |t|
    t.bigint "franchise_id", null: false
    t.string "status", default: "pending", null: false
    t.decimal "total_amount", precision: 10, scale: 2, default: "0.0"
    t.text "notes"
    t.text "rejection_reason"
    t.bigint "reviewed_by_id"
    t.datetime "reviewed_at"
    t.integer "items_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["franchise_id"], name: "index_franchise_returns_on_franchise_id"
    t.index ["reviewed_by_id"], name: "index_franchise_returns_on_reviewed_by_id"
    t.index ["status"], name: "index_franchise_returns_on_status"
  end

  create_table "franchise_stock_movements", force: :cascade do |t|
    t.bigint "franchise_id", null: false
    t.bigint "product_id", null: false
    t.string "reference_type", null: false
    t.integer "reference_id"
    t.string "movement_type", null: false
    t.decimal "quantity", precision: 10, scale: 2, null: false
    t.decimal "stock_before", precision: 10, scale: 2, null: false
    t.decimal "stock_after", precision: 10, scale: 2, null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["franchise_id", "product_id"], name: "idx_franchise_stock_movements_franchise_product"
    t.index ["franchise_id"], name: "index_franchise_stock_movements_on_franchise_id"
    t.index ["product_id"], name: "index_franchise_stock_movements_on_product_id"
    t.index ["reference_type", "reference_id"], name: "idx_franchise_stock_movements_ref_type_id"
  end

  create_table "franchise_stock_request_items", force: :cascade do |t|
    t.bigint "franchise_stock_request_id", null: false
    t.bigint "product_id", null: false
    t.bigint "product_variant_id"
    t.decimal "quantity", precision: 10, scale: 2, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["franchise_stock_request_id"], name: "idx_franchise_stock_request_items_request"
    t.index ["product_id"], name: "index_franchise_stock_request_items_on_product_id"
    t.index ["product_variant_id"], name: "index_franchise_stock_request_items_on_product_variant_id"
  end

  create_table "franchise_stock_requests", force: :cascade do |t|
    t.bigint "franchise_id", null: false
    t.string "status", default: "pending", null: false
    t.text "notes"
    t.string "discount_type"
    t.decimal "discount_value", precision: 10, scale: 2
    t.decimal "discount_amount", precision: 10, scale: 2
    t.bigint "booking_id"
    t.bigint "reviewed_by_id"
    t.datetime "reviewed_at"
    t.text "rejection_reason"
    t.integer "items_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["booking_id"], name: "index_franchise_stock_requests_on_booking_id"
    t.index ["franchise_id", "status"], name: "idx_franchise_stock_requests_franchise_status"
    t.index ["reviewed_by_id"], name: "index_franchise_stock_requests_on_reviewed_by_id"
    t.index ["status"], name: "index_franchise_stock_requests_on_status"
  end

  create_table "franchise_wallet_transactions", force: :cascade do |t|
    t.bigint "franchise_wallet_id", null: false
    t.string "transaction_type", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.decimal "balance_after", precision: 10, scale: 2, null: false
    t.string "description"
    t.string "reference_number"
    t.bigint "booking_id"
    t.json "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["booking_id"], name: "index_franchise_wallet_transactions_on_booking_id"
    t.index ["franchise_wallet_id"], name: "index_franchise_wallet_transactions_on_franchise_wallet_id"
    t.index ["reference_number"], name: "index_franchise_wallet_transactions_on_reference_number", unique: true
  end

  create_table "franchise_wallets", force: :cascade do |t|
    t.bigint "franchise_id", null: false
    t.decimal "balance", precision: 10, scale: 2, default: "0.0", null: false
    t.boolean "status", default: true
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["franchise_id"], name: "index_franchise_wallets_on_franchise_id", unique: true
  end

  create_table "franchise_withdrawal_request_bookings", force: :cascade do |t|
    t.bigint "franchise_withdrawal_request_id", null: false
    t.bigint "booking_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["booking_id"], name: "index_franchise_withdrawal_request_bookings_on_booking_id"
    t.index ["booking_id"], name: "index_fwrb_on_booking_id_unique", unique: true
    t.index ["franchise_withdrawal_request_id"], name: "idx_on_franchise_withdrawal_request_id_ca08eb84a4"
  end

  create_table "franchise_withdrawal_requests", force: :cascade do |t|
    t.bigint "franchise_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "status", default: "pending", null: false
    t.datetime "requested_at"
    t.datetime "approved_at"
    t.bigint "approved_by_user_id"
    t.datetime "paid_at"
    t.string "payment_reference"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "booking_id"
    t.index ["approved_by_user_id"], name: "index_franchise_withdrawal_requests_on_approved_by_user_id"
    t.index ["booking_id"], name: "index_franchise_withdrawal_requests_on_booking_id"
    t.index ["created_at"], name: "index_franchise_withdrawal_requests_on_created_at"
    t.index ["franchise_id"], name: "index_franchise_withdrawal_requests_on_franchise_id"
    t.index ["status"], name: "index_franchise_withdrawal_requests_on_status"
  end

  create_table "franchises", force: :cascade do |t|
    t.string "name"
    t.string "email"
    t.string "mobile"
    t.string "contact_person_name"
    t.string "business_type"
    t.text "address"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.string "pan_no"
    t.string "gst_no"
    t.string "license_no"
    t.date "establishment_date"
    t.string "territory"
    t.decimal "franchise_fee"
    t.decimal "commission_percentage"
    t.boolean "status"
    t.text "notes"
    t.string "password_digest"
    t.string "auto_generated_password"
    t.decimal "longitude"
    t.decimal "latitude"
    t.string "whatsapp_number"
    t.string "profile_image"
    t.text "business_documents"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["email"], name: "index_franchises_on_email", unique: true
    t.index ["mobile"], name: "index_franchises_on_mobile", unique: true
    t.index ["pan_no"], name: "index_franchises_on_pan_no", unique: true
    t.index ["status"], name: "index_franchises_on_status"
    t.index ["user_id"], name: "index_franchises_on_user_id"
  end

  create_table "invoice_items", force: :cascade do |t|
    t.bigint "invoice_id", null: false
    t.bigint "milk_delivery_task_id"
    t.text "description"
    t.decimal "quantity"
    t.decimal "unit_price"
    t.decimal "total_amount"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "product_id"
    t.index ["invoice_id"], name: "index_invoice_items_on_invoice_id"
    t.index ["milk_delivery_task_id"], name: "index_invoice_items_on_milk_delivery_task_id"
    t.index ["product_id"], name: "index_invoice_items_on_product_id"
  end

  create_table "invoices", force: :cascade do |t|
    t.string "invoice_number"
    t.string "payout_type"
    t.integer "payout_id"
    t.decimal "total_amount"
    t.string "status"
    t.date "invoice_date"
    t.date "due_date"
    t.datetime "paid_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "customer_id"
    t.integer "payment_status"
    t.string "share_token"
    t.boolean "quick_invoice", default: false
    t.decimal "paid_amount", precision: 10, scale: 2, default: "0.0"
    t.decimal "delivery_charge", precision: 10, scale: 2, default: "0.0"
    t.index ["created_at"], name: "index_invoices_on_created_at"
    t.index ["customer_id"], name: "index_invoices_on_customer_id"
    t.index ["invoice_date"], name: "index_invoices_on_invoice_date"
    t.index ["invoice_number"], name: "index_invoices_on_invoice_number", unique: true
    t.index ["payment_status"], name: "index_invoices_on_payment_status"
    t.index ["payout_id"], name: "index_invoices_on_payout_id"
    t.index ["share_token"], name: "index_invoices_on_share_token", unique: true
    t.index ["status"], name: "index_invoices_on_status"
  end

  create_table "leads", force: :cascade do |t|
    t.string "name"
    t.string "contact_number"
    t.string "email"
    t.string "current_stage"
    t.string "lead_source"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "product_category"
    t.string "product_subcategory"
    t.string "customer_type"
    t.integer "affiliate_id"
    t.boolean "is_direct"
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "company_name"
    t.string "gender"
    t.string "marital_status"
    t.string "pan_no"
    t.string "gst_no"
    t.decimal "height"
    t.decimal "weight"
    t.decimal "annual_income"
    t.string "business_job"
    t.index ["affiliate_id"], name: "index_leads_on_affiliate_id"
    t.index ["contact_number"], name: "index_leads_on_contact_number"
    t.index ["created_at"], name: "index_leads_on_created_at"
    t.index ["current_stage"], name: "index_leads_on_current_stage"
    t.index ["email"], name: "index_leads_on_email"
    t.index ["lead_source"], name: "index_leads_on_lead_source"
    t.index ["product_category"], name: "index_leads_on_product_category"
    t.index ["product_subcategory"], name: "index_leads_on_product_subcategory"
  end

  create_table "milk_delivery_tasks", force: :cascade do |t|
    t.bigint "subscription_id"
    t.bigint "customer_id", null: false
    t.bigint "product_id", null: false
    t.decimal "quantity", precision: 10, scale: 2
    t.string "unit"
    t.date "delivery_date"
    t.bigint "delivery_person_id"
    t.string "status", default: "pending"
    t.datetime "assigned_at"
    t.datetime "completed_at"
    t.text "delivery_notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "invoiced", default: false
    t.datetime "invoiced_at"
    t.index ["customer_id", "delivery_date"], name: "index_milk_delivery_tasks_on_customer_id_and_delivery_date"
    t.index ["customer_id"], name: "index_milk_delivery_tasks_on_customer_id"
    t.index ["delivery_date"], name: "index_milk_delivery_tasks_on_delivery_date"
    t.index ["delivery_person_id", "delivery_date"], name: "idx_on_delivery_person_id_delivery_date_8b580f1b82"
    t.index ["delivery_person_id"], name: "index_milk_delivery_tasks_on_delivery_person_id"
    t.index ["product_id"], name: "index_milk_delivery_tasks_on_product_id"
    t.index ["status"], name: "index_milk_delivery_tasks_on_status"
    t.index ["subscription_id"], name: "index_milk_delivery_tasks_on_subscription_id"
  end

  create_table "milk_subscriptions", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.bigint "product_id", null: false
    t.decimal "quantity", precision: 10, scale: 2
    t.string "unit", default: "liter"
    t.date "start_date"
    t.date "end_date"
    t.string "delivery_time", default: "morning"
    t.string "delivery_pattern", default: "daily"
    t.text "specific_dates"
    t.decimal "total_amount", precision: 10, scale: 2
    t.string "status", default: "active"
    t.boolean "is_active", default: true
    t.integer "created_by"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "delivery_person_id"
    t.index ["created_at"], name: "index_milk_subscriptions_on_created_at"
    t.index ["customer_id"], name: "index_milk_subscriptions_on_customer_id"
    t.index ["delivery_person_id"], name: "index_milk_subscriptions_on_delivery_person_id"
    t.index ["is_active"], name: "index_milk_subscriptions_on_is_active"
    t.index ["product_id"], name: "index_milk_subscriptions_on_product_id"
    t.index ["start_date", "end_date"], name: "idx_milk_subscriptions_dates"
    t.index ["status"], name: "idx_milk_subscriptions_status"
  end

  create_table "notes", force: :cascade do |t|
    t.string "title", null: false
    t.string "paid_to", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.string "payment_method", null: false
    t.string "reference_number"
    t.text "description"
    t.string "status", default: "pending"
    t.date "note_date", default: -> { "CURRENT_DATE" }, null: false
    t.bigint "created_by_user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "paid_from"
    t.string "paid_to_category"
    t.index ["created_by_user_id"], name: "index_notes_on_created_by_user_id"
    t.index ["note_date"], name: "index_notes_on_note_date"
    t.index ["payment_method"], name: "index_notes_on_payment_method"
    t.index ["status"], name: "index_notes_on_status"
  end

  create_table "notifications", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.string "title"
    t.text "message"
    t.string "notification_type"
    t.json "data"
    t.boolean "read"
    t.datetime "read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_notifications_on_customer_id"
  end

  create_table "order_items", force: :cascade do |t|
    t.integer "order_id"
    t.integer "product_id"
    t.integer "quantity"
    t.decimal "price"
    t.decimal "total"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "product_variant_id"
    t.index ["order_id"], name: "index_order_items_on_order_id"
    t.index ["product_id"], name: "index_order_items_on_product_id"
    t.index ["product_variant_id"], name: "index_order_items_on_product_variant_id"
  end

  create_table "orders", force: :cascade do |t|
    t.integer "customer_id"
    t.integer "user_id"
    t.string "order_number"
    t.datetime "order_date"
    t.string "status"
    t.string "payment_method"
    t.string "payment_status"
    t.decimal "subtotal"
    t.decimal "tax_amount"
    t.decimal "discount_amount"
    t.decimal "shipping_amount"
    t.decimal "total_amount"
    t.text "notes"
    t.text "order_items"
    t.string "customer_name"
    t.string "customer_email"
    t.string "customer_phone"
    t.text "delivery_address"
    t.string "tracking_number"
    t.datetime "delivered_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "processing_notes"
    t.integer "estimated_processing_time"
    t.datetime "processing_started_at"
    t.string "packed_by"
    t.decimal "package_weight"
    t.string "package_dimensions"
    t.text "packing_notes"
    t.datetime "packed_at"
    t.string "shipping_carrier"
    t.date "estimated_delivery_date"
    t.decimal "shipping_cost"
    t.text "shipping_notes"
    t.datetime "shipped_at"
    t.string "delivered_to"
    t.string "delivery_location"
    t.text "delivery_notes"
    t.datetime "cancelled_at"
    t.string "cancellation_reason"
    t.string "refund_method"
    t.decimal "refund_amount"
    t.text "cancellation_notes"
    t.boolean "invoice_generated", default: false
    t.string "invoice_number"
    t.decimal "cash_received", precision: 10, scale: 2
    t.decimal "change_amount", precision: 10, scale: 2
    t.string "order_stage", default: "draft"
    t.datetime "booking_date"
    t.integer "booking_id"
    t.index ["booking_id"], name: "index_orders_on_booking_id"
    t.index ["created_at"], name: "index_orders_on_created_at"
    t.index ["customer_id"], name: "index_orders_on_customer_id"
    t.index ["order_number"], name: "index_orders_on_order_number", unique: true
    t.index ["order_stage"], name: "index_orders_on_order_stage"
    t.index ["payment_status"], name: "index_orders_on_payment_status"
    t.index ["status"], name: "index_orders_on_status"
    t.index ["user_id"], name: "index_orders_on_user_id"
  end

  create_table "otp_verifications", force: :cascade do |t|
    t.string "mobile", null: false
    t.string "otp_digest", null: false
    t.string "purpose", default: "login", null: false
    t.integer "attempts", default: 0, null: false
    t.datetime "expires_at", null: false
    t.datetime "verified_at"
    t.string "request_ip"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["mobile", "created_at"], name: "index_otp_verifications_on_mobile_and_created_at"
  end

  create_table "page_views", force: :cascade do |t|
    t.datetime "visited_at", null: false
    t.string "path", null: false
    t.string "page", null: false
    t.string "visitor_id", limit: 32, null: false
    t.boolean "new_visitor", default: false, null: false
    t.string "device", limit: 16
    t.string "browser", limit: 32
    t.string "os", limit: 32
    t.string "referrer_host"
    t.string "utm_source"
    t.string "country"
    t.string "region"
    t.string "city"
    t.string "kind", limit: 8, default: "view", null: false
    t.string "section", limit: 16, default: "store", null: false
    t.string "user_type", limit: 16
    t.bigint "user_id"
    t.string "label", limit: 120
    t.string "target"
    t.integer "duration"
    t.index ["user_type", "user_id", "visited_at"], name: "index_page_views_on_user_type_and_user_id_and_visited_at", where: "(user_id IS NOT NULL)"
    t.index ["visited_at"], name: "index_page_views_on_visited_at", include: ["visitor_id"]
    t.index ["visitor_id", "visited_at"], name: "index_page_views_on_visitor_id_and_visited_at"
  end

  create_table "pending_amounts", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.decimal "amount"
    t.text "description"
    t.date "pending_date"
    t.integer "status"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_pending_amounts_on_created_at"
    t.index ["customer_id"], name: "index_pending_amounts_on_customer_id"
    t.index ["pending_date"], name: "index_pending_amounts_on_pending_date"
    t.index ["status"], name: "index_pending_amounts_on_status"
  end

  create_table "permissions", force: :cascade do |t|
    t.string "name", null: false
    t.string "resource"
    t.string "action"
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_permissions_on_name", unique: true
    t.index ["resource", "action"], name: "index_permissions_on_resource_and_action"
  end

  create_table "product_ratings", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.bigint "customer_id"
    t.bigint "user_id"
    t.integer "rating", null: false
    t.text "comment"
    t.integer "status", default: 0
    t.string "reviewer_name"
    t.string "reviewer_email"
    t.boolean "verified_purchase", default: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id", "product_id"], name: "index_product_ratings_on_customer_id_and_product_id", unique: true, where: "(customer_id IS NOT NULL)"
    t.index ["customer_id"], name: "index_product_ratings_on_customer_id"
    t.index ["product_id", "rating"], name: "index_product_ratings_on_product_id_and_rating"
    t.index ["product_id", "status"], name: "index_product_ratings_on_product_id_and_status"
    t.index ["user_id", "product_id"], name: "index_product_ratings_on_user_id_and_product_id", unique: true, where: "(user_id IS NOT NULL)"
    t.index ["user_id"], name: "index_product_ratings_on_user_id"
  end

  create_table "product_reviews", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.bigint "customer_id"
    t.bigint "user_id"
    t.integer "rating", null: false
    t.text "comment"
    t.string "reviewer_name"
    t.string "reviewer_email"
    t.integer "status", default: 0
    t.boolean "verified_purchase", default: false
    t.integer "helpful_count", default: 0
    t.text "pros"
    t.text "cons"
    t.string "title"
    t.json "images_data"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id", "product_id"], name: "index_product_reviews_on_customer_id_and_product_id", unique: true, where: "(customer_id IS NOT NULL)"
    t.index ["customer_id"], name: "index_product_reviews_on_customer_id"
    t.index ["product_id", "created_at"], name: "index_product_reviews_on_product_id_and_created_at"
    t.index ["product_id", "rating"], name: "index_product_reviews_on_product_id_and_rating"
    t.index ["product_id", "status"], name: "index_product_reviews_on_product_id_and_status"
    t.index ["user_id"], name: "index_product_reviews_on_user_id"
  end

  create_table "product_variants", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.decimal "weight", precision: 8, scale: 3, null: false
    t.string "unit", default: "Kg", null: false
    t.decimal "buying_price", precision: 10, scale: 2, default: "0.0"
    t.decimal "selling_price", precision: 10, scale: 2, null: false
    t.boolean "discount_enabled", default: false
    t.string "discount_type"
    t.decimal "discount_value", precision: 10, scale: 2
    t.decimal "discount_amount", precision: 10, scale: 2
    t.integer "available_stock", default: 0, null: false
    t.boolean "is_default", default: false
    t.integer "display_order", default: 0
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.decimal "gst_percentage", precision: 5, scale: 2
    t.decimal "gst_amount", precision: 10, scale: 2
    t.decimal "final_price_with_gst", precision: 10, scale: 2
    t.integer "low_stock_threshold", default: 10
    t.decimal "b2b_selling_price", precision: 10, scale: 2
    t.index ["is_default"], name: "index_product_variants_on_is_default"
    t.index ["product_id", "weight", "unit"], name: "index_product_variants_uniqueness", unique: true
    t.index ["product_id"], name: "index_product_variants_on_product_id"
  end

  create_table "products", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.bigint "category_id", null: false
    t.decimal "price", precision: 10, scale: 2, null: false
    t.decimal "discount_price", precision: 10, scale: 2
    t.integer "stock", default: 0
    t.string "status", default: "active"
    t.string "sku", null: false
    t.decimal "weight", precision: 8, scale: 3
    t.string "dimensions"
    t.text "meta_title"
    t.text "meta_description"
    t.text "tags"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "discount_type"
    t.decimal "discount_value", precision: 10, scale: 2
    t.decimal "original_price", precision: 10, scale: 2
    t.decimal "discount_amount", precision: 10, scale: 2
    t.boolean "is_discounted", default: false
    t.boolean "gst_enabled", default: false
    t.decimal "gst_percentage", precision: 5, scale: 2
    t.decimal "cgst_percentage", precision: 5, scale: 2
    t.decimal "sgst_percentage", precision: 5, scale: 2
    t.decimal "igst_percentage", precision: 5, scale: 2
    t.decimal "gst_amount", precision: 10, scale: 2
    t.decimal "cgst_amount", precision: 10, scale: 2
    t.decimal "sgst_amount", precision: 10, scale: 2
    t.decimal "igst_amount", precision: 10, scale: 2
    t.decimal "final_amount_with_gst", precision: 10, scale: 2
    t.decimal "buying_price", precision: 10, scale: 2
    t.decimal "yesterday_price", precision: 10, scale: 2
    t.decimal "today_price", precision: 10, scale: 2
    t.decimal "price_change_percentage", precision: 5, scale: 2
    t.datetime "last_price_update"
    t.text "price_history"
    t.boolean "is_occasional_product", default: false, null: false
    t.datetime "occasional_start_date"
    t.datetime "occasional_end_date"
    t.text "occasional_description"
    t.boolean "occasional_auto_hide", default: true, null: false
    t.string "product_type", default: "Grocery"
    t.string "occasional_schedule_type"
    t.string "occasional_recurring_from_day"
    t.time "occasional_recurring_from_time"
    t.string "occasional_recurring_to_day"
    t.time "occasional_recurring_to_time"
    t.boolean "is_subscription_enabled", default: false
    t.string "unit_type"
    t.integer "minimum_stock_alert"
    t.decimal "default_selling_price"
    t.string "hsn_code"
    t.string "image_url"
    t.text "additional_images_urls"
    t.integer "display_order"
    t.decimal "base_price_excluding_gst"
    t.string "r2_image_url"
    t.text "r2_additional_images"
    t.boolean "has_multiple_quantities", default: false, null: false
    t.string "barcode"
    t.decimal "b2b_price", precision: 10, scale: 2
    t.index ["barcode"], name: "index_products_on_barcode", unique: true
    t.index ["category_id"], name: "index_products_on_category_id"
    t.index ["created_at"], name: "index_products_on_created_at"
    t.index ["is_occasional_product", "occasional_start_date", "occasional_end_date"], name: "index_products_on_occasional_dates"
    t.index ["is_occasional_product"], name: "index_products_on_is_occasional_product"
    t.index ["is_subscription_enabled"], name: "index_products_on_is_subscription_enabled"
    t.index ["last_price_update"], name: "index_products_on_last_price_update"
    t.index ["name"], name: "index_products_on_name"
    t.index ["product_type"], name: "index_products_on_product_type"
    t.index ["sku"], name: "index_products_on_sku", unique: true
    t.index ["status"], name: "index_products_on_status"
    t.index ["status", "name"], name: "index_products_on_status_and_name"
  end

  create_table "referrals", force: :cascade do |t|
    t.bigint "affiliate_id"
    t.string "referred_name"
    t.string "referred_mobile"
    t.string "referred_email"
    t.date "referral_date"
    t.string "status"
    t.text "notes"
    t.datetime "converted_at"
    t.bigint "customer_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "referring_customer_id"
    t.string "referral_source", default: "affiliate"
    t.index ["affiliate_id"], name: "index_referrals_on_affiliate_id"
    t.index ["created_at"], name: "index_referrals_on_created_at"
    t.index ["customer_id"], name: "index_referrals_on_customer_id"
    t.index ["referral_source"], name: "index_referrals_on_referral_source"
    t.index ["referred_email"], name: "index_referrals_on_referred_email", unique: true
    t.index ["referred_mobile"], name: "index_referrals_on_referred_mobile", unique: true
    t.index ["referring_customer_id"], name: "index_referrals_on_referring_customer_id"
    t.index ["status"], name: "index_referrals_on_status"
  end

  create_table "roles", force: :cascade do |t|
    t.string "name"
    t.text "description"
    t.boolean "status"
    t.text "permissions"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_roles_on_name", unique: true
    t.index ["status"], name: "index_roles_on_status"
  end

  create_table "sale_items", force: :cascade do |t|
    t.bigint "booking_id", null: false
    t.bigint "product_id", null: false
    t.bigint "stock_batch_id", null: false
    t.decimal "quantity"
    t.decimal "selling_price"
    t.decimal "purchase_price"
    t.decimal "profit_amount"
    t.decimal "line_total"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["booking_id"], name: "index_sale_items_on_booking_id"
    t.index ["product_id"], name: "index_sale_items_on_product_id"
    t.index ["stock_batch_id"], name: "index_sale_items_on_stock_batch_id"
  end

  create_table "solid_cache_entries", force: :cascade do |t|
    t.binary "key", null: false
    t.binary "value", null: false
    t.datetime "created_at", null: false
    t.bigint "key_hash", null: false
    t.integer "byte_size", null: false
    t.index ["byte_size"], name: "index_solid_cache_entries_on_byte_size"
    t.index ["key_hash", "byte_size"], name: "index_solid_cache_entries_on_key_hash_and_byte_size"
    t.index ["key_hash"], name: "index_solid_cache_entries_on_key_hash", unique: true
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "staff_attendances", force: :cascade do |t|
    t.bigint "staff_member_id", null: false
    t.date "attendance_date", null: false
    t.string "status", default: "present", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["staff_member_id", "attendance_date"], name: "index_staff_attendances_on_member_and_date", unique: true
    t.index ["staff_member_id"], name: "index_staff_attendances_on_staff_member_id"
  end

  create_table "staff_members", force: :cascade do |t|
    t.bigint "store_id", null: false
    t.string "name", null: false
    t.string "mobile"
    t.string "email"
    t.string "designation"
    t.decimal "monthly_salary", precision: 10, scale: 2, default: "0.0", null: false
    t.date "joining_date"
    t.string "status", default: "active", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["status"], name: "index_staff_members_on_status"
    t.index ["store_id"], name: "index_staff_members_on_store_id"
  end

  create_table "staff_payments", force: :cascade do |t|
    t.bigint "staff_member_id", null: false
    t.decimal "amount", precision: 10, scale: 2, null: false
    t.date "payment_date", null: false
    t.integer "month", null: false
    t.integer "year", null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["payment_date"], name: "index_staff_payments_on_payment_date"
    t.index ["staff_member_id", "year", "month"], name: "index_staff_payments_on_member_and_period"
    t.index ["staff_member_id"], name: "index_staff_payments_on_staff_member_id"
  end

  create_table "stock_batches", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.bigint "vendor_id", null: false
    t.bigint "vendor_purchase_id"
    t.decimal "quantity_purchased"
    t.decimal "quantity_remaining"
    t.decimal "purchase_price"
    t.decimal "selling_price"
    t.date "batch_date"
    t.string "status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "store_id"
    t.bigint "product_variant_id"
    t.index ["product_id", "store_id"], name: "index_stock_batches_on_product_id_and_store_id"
    t.index ["product_variant_id"], name: "index_stock_batches_on_product_variant_id"
    t.index ["store_id", "status"], name: "index_stock_batches_on_store_id_and_status"
    t.index ["store_id"], name: "index_stock_batches_on_store_id"
    t.index ["vendor_id"], name: "index_stock_batches_on_vendor_id"
    t.index ["vendor_purchase_id"], name: "index_stock_batches_on_vendor_purchase_id"
    t.index ["product_id", "store_id"], name: "index_stock_batches_active_on_product_and_store", where: "(((status)::text = 'active'::text) AND (quantity_remaining > 0))", include: ["quantity_remaining"]
  end

  create_table "stock_movements", force: :cascade do |t|
    t.bigint "product_id", null: false
    t.string "reference_type", null: false
    t.integer "reference_id"
    t.string "movement_type", null: false
    t.decimal "quantity", precision: 10, scale: 2, null: false
    t.decimal "stock_before", precision: 10, scale: 2, null: false
    t.decimal "stock_after", precision: 10, scale: 2, null: false
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "idx_stock_movements_created_at"
    t.index ["movement_type"], name: "idx_stock_movements_movement_type"
    t.index ["product_id", "created_at"], name: "idx_stock_movements_product_created"
    t.index ["reference_type", "reference_id"], name: "idx_stock_movements_ref_type_id"
  end

  create_table "stock_transfers", force: :cascade do |t|
    t.bigint "from_store_id"
    t.bigint "to_store_id", null: false
    t.bigint "product_id", null: false
    t.bigint "requested_by_id", null: false
    t.bigint "approved_by_id"
    t.decimal "quantity", precision: 10, scale: 2, null: false
    t.string "status", default: "pending", null: false
    t.text "notes"
    t.text "rejection_reason"
    t.datetime "approved_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "product_variant_id"
    t.string "transfer_group_id"
    t.index ["approved_by_id"], name: "index_stock_transfers_on_approved_by_id"
    t.index ["created_at"], name: "index_stock_transfers_on_created_at"
    t.index ["from_store_id"], name: "index_stock_transfers_on_from_store_id"
    t.index ["product_id"], name: "index_stock_transfers_on_product_id"
    t.index ["product_variant_id"], name: "index_stock_transfers_on_product_variant_id"
    t.index ["requested_by_id"], name: "index_stock_transfers_on_requested_by_id"
    t.index ["status"], name: "index_stock_transfers_on_status"
    t.index ["to_store_id"], name: "index_stock_transfers_on_to_store_id"
    t.index ["transfer_group_id"], name: "index_stock_transfers_on_transfer_group_id"
    t.index ["transfer_group_id", "created_at"], name: "index_stock_transfers_on_transfer_group_id_and_created_at"
  end

  create_table "store_inventories", force: :cascade do |t|
    t.bigint "store_id", null: false
    t.bigint "product_id", null: false
    t.bigint "product_variant_id"
    t.decimal "quantity", precision: 12, scale: 3, default: "0.0", null: false
    t.integer "low_stock_threshold", default: 10, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["product_id"], name: "index_store_inventories_on_product_id"
    t.index ["product_variant_id"], name: "index_store_inventories_on_product_variant_id"
    t.index ["store_id", "product_id", "product_variant_id"], name: "index_store_inventories_uniqueness", unique: true
    t.index ["store_id"], name: "index_store_inventories_on_store_id"
  end

  create_table "stores", force: :cascade do |t|
    t.string "name"
    t.text "description"
    t.text "address"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.string "contact_person"
    t.string "contact_mobile"
    t.string "email"
    t.boolean "status"
    t.string "gst_no"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "store_admin_user_id"
    t.string "admin_plain_password"
    t.integer "auto_transfer_threshold", default: 10
    t.boolean "is_main_inventory", default: false
    t.decimal "commission_percentage", precision: 5, scale: 2, default: "0.0"
    t.index ["status"], name: "index_stores_on_status"
    t.index ["store_admin_user_id"], name: "index_stores_on_store_admin_user_id"
  end

  create_table "sub_agents", force: :cascade do |t|
    t.string "first_name"
    t.string "last_name"
    t.string "middle_name"
    t.string "email"
    t.string "mobile"
    t.string "password_digest"
    t.string "plain_password"
    t.string "original_password"
    t.integer "role_id"
    t.string "gender"
    t.date "birth_date"
    t.string "pan_no"
    t.string "aadhar_no"
    t.string "gst_no"
    t.string "company_name"
    t.text "address"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.string "country"
    t.string "profile_picture"
    t.string "bank_name"
    t.string "account_no"
    t.string "ifsc_code"
    t.string "account_holder_name"
    t.string "account_type"
    t.string "upi_id"
    t.string "emergency_contact_name"
    t.string "emergency_contact_mobile"
    t.date "joining_date"
    t.decimal "salary", precision: 10, scale: 2
    t.text "notes"
    t.integer "status", default: 0
    t.integer "distributor_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["aadhar_no"], name: "index_sub_agents_on_aadhar_no", unique: true
    t.index ["created_at"], name: "index_sub_agents_on_created_at"
    t.index ["distributor_id"], name: "index_sub_agents_on_distributor_id"
    t.index ["email"], name: "index_sub_agents_on_email", unique: true
    t.index ["mobile"], name: "index_sub_agents_on_mobile", unique: true
    t.index ["pan_no"], name: "index_sub_agents_on_pan_no", unique: true
    t.index ["role_id"], name: "index_sub_agents_on_role_id"
    t.index ["status"], name: "index_sub_agents_on_status"
  end

  create_table "subscription_templates", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.bigint "product_id", null: false
    t.bigint "delivery_person_id"
    t.decimal "quantity", precision: 8, scale: 2
    t.string "unit"
    t.decimal "price", precision: 10, scale: 2
    t.string "delivery_time"
    t.boolean "is_active"
    t.string "template_name"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_subscription_templates_on_customer_id"
    t.index ["delivery_person_id"], name: "index_subscription_templates_on_delivery_person_id"
    t.index ["is_active"], name: "index_subscription_templates_on_is_active"
    t.index ["product_id"], name: "index_subscription_templates_on_product_id"
  end

  create_table "system_settings", force: :cascade do |t|
    t.string "key"
    t.text "value"
    t.string "setting_type"
    t.text "description"
    t.decimal "default_main_agent_commission"
    t.decimal "default_affiliate_commission"
    t.decimal "default_ambassador_commission"
    t.decimal "default_company_expenses"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "business_name"
    t.text "address"
    t.string "mobile"
    t.string "email"
    t.string "gstin"
    t.string "pan_number"
    t.string "account_holder_name"
    t.string "bank_name"
    t.string "account_number"
    t.string "ifsc_code"
    t.string "upi_id"
    t.string "qr_code_path"
    t.text "terms_and_conditions"
    t.boolean "collect_from_store_enabled"
    t.boolean "delivery_only_at_shop"
    t.text "shop_addresses"
    t.boolean "low_stock_alert_enabled", default: false
    t.integer "low_stock_alert_threshold", default: 10
    t.string "low_stock_alert_email"
    t.string "invoice_template", default: "classic"
    t.string "logo_url"
    t.string "website"
    t.boolean "franchise_commission_enabled", default: false
    t.boolean "otp_login_enabled", default: false
    t.text "home_page_images"
    t.text "site_gallery_images"
    t.boolean "customer_wallet_enabled", default: false
    t.text "client3_hero_images"
    t.string "client3_story_image_url"
    t.string "client3_testimonial1_image_url"
    t.string "client3_testimonial2_image_url"
    t.string "client3_video1_id"
    t.string "client3_video2_id"
    t.string "client3_video3_id"
    t.boolean "franchise_delivery_assignment_enabled", default: false
    t.boolean "stock_allocation_at_delivery_enabled", default: false
    t.boolean "allow_pre_booking_enabled", default: false
    t.boolean "split_feature_enabled", default: false
    t.index ["key"], name: "index_system_settings_on_key", unique: true
  end

  create_table "user_roles", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.boolean "active", default: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_user_roles_on_name", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "first_name", null: false
    t.string "last_name", null: false
    t.string "email", null: false
    t.string "mobile"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "middle_name"
    t.string "encrypted_password"
    t.string "user_type", default: "admin"
    t.string "role", default: "super_admin"
    t.integer "role_id"
    t.boolean "status", default: true
    t.boolean "is_active", default: true
    t.boolean "is_verified", default: false
    t.date "birth_date"
    t.string "gender"
    t.string "pan_no"
    t.string "aadhar_no"
    t.string "gst_no"
    t.string "company_name"
    t.text "address"
    t.string "city"
    t.string "state"
    t.string "pincode"
    t.string "country", default: "India"
    t.string "profile_picture"
    t.string "bank_name"
    t.string "account_no"
    t.string "ifsc_code"
    t.string "account_holder_name"
    t.string "account_type"
    t.string "upi_id"
    t.string "emergency_contact_name"
    t.string "emergency_contact_mobile"
    t.string "department"
    t.string "designation"
    t.date "joining_date"
    t.decimal "salary", precision: 10, scale: 2
    t.string "employee_id"
    t.integer "reporting_manager_id"
    t.text "permissions"
    t.text "sidebar_permissions"
    t.datetime "last_login_at"
    t.integer "login_count", default: 0
    t.datetime "email_verified_at"
    t.datetime "mobile_verified_at"
    t.boolean "two_factor_enabled", default: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "confirmation_sent_at"
    t.string "unlock_token"
    t.datetime "locked_at"
    t.integer "failed_attempts", default: 0
    t.text "notes"
    t.integer "created_by"
    t.integer "updated_by"
    t.datetime "deleted_at"
    t.string "original_password"
    t.string "authenticatable_type"
    t.bigint "authenticatable_id"
    t.integer "assigned_store_id"
    t.text "store_permissions"
    t.datetime "last_store_access"
    t.index ["aadhar_no"], name: "index_users_on_aadhar_no", unique: true
    t.index ["assigned_store_id"], name: "index_users_on_assigned_store_id"
    t.index ["authenticatable_type", "authenticatable_id"], name: "index_users_on_authenticatable"
    t.index ["confirmation_token"], name: "index_users_on_confirmation_token", unique: true
    t.index ["deleted_at"], name: "index_users_on_deleted_at"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["employee_id"], name: "index_users_on_employee_id", unique: true
    t.index ["is_active"], name: "index_users_on_is_active"
    t.index ["mobile"], name: "index_users_on_mobile", unique: true
    t.index ["pan_no"], name: "index_users_on_pan_no", unique: true
    t.index ["reporting_manager_id"], name: "index_users_on_reporting_manager_id"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["role"], name: "index_users_on_role"
    t.index ["role_id"], name: "index_users_on_role_id"
    t.index ["status"], name: "index_users_on_status"
    t.index ["unlock_token"], name: "index_users_on_unlock_token", unique: true
    t.index ["user_type"], name: "index_users_on_user_type"
  end

  create_table "vendor_invoices", force: :cascade do |t|
    t.bigint "vendor_purchase_id", null: false
    t.string "invoice_number"
    t.decimal "total_amount"
    t.integer "status"
    t.date "invoice_date"
    t.string "share_token"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["invoice_number"], name: "index_vendor_invoices_on_invoice_number", unique: true
    t.index ["share_token"], name: "index_vendor_invoices_on_share_token", unique: true
    t.index ["vendor_purchase_id"], name: "index_vendor_invoices_on_vendor_purchase_id"
  end

  create_table "vendor_payments", force: :cascade do |t|
    t.bigint "vendor_id", null: false
    t.bigint "vendor_purchase_id", null: false
    t.decimal "amount_paid"
    t.date "payment_date"
    t.string "payment_mode"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["payment_date"], name: "index_vendor_payments_on_payment_date"
    t.index ["vendor_id"], name: "index_vendor_payments_on_vendor_id"
    t.index ["vendor_purchase_id"], name: "index_vendor_payments_on_vendor_purchase_id"
  end

  create_table "vendor_purchase_items", force: :cascade do |t|
    t.bigint "vendor_purchase_id", null: false
    t.bigint "product_id", null: false
    t.decimal "quantity"
    t.decimal "purchase_price"
    t.decimal "selling_price"
    t.decimal "line_total"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "product_variant_id"
    t.index ["product_id"], name: "index_vendor_purchase_items_on_product_id"
    t.index ["product_variant_id"], name: "index_vendor_purchase_items_on_product_variant_id"
    t.index ["vendor_purchase_id"], name: "index_vendor_purchase_items_on_vendor_purchase_id"
  end

  create_table "vendor_purchases", force: :cascade do |t|
    t.bigint "vendor_id", null: false
    t.date "purchase_date"
    t.decimal "total_amount"
    t.decimal "paid_amount"
    t.string "status"
    t.text "notes"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_vendor_purchases_on_created_at"
    t.index ["purchase_date"], name: "index_vendor_purchases_on_purchase_date"
    t.index ["status"], name: "index_vendor_purchases_on_status"
    t.index ["vendor_id"], name: "index_vendor_purchases_on_vendor_id"
  end

  create_table "vendors", force: :cascade do |t|
    t.string "name"
    t.string "phone"
    t.string "email"
    t.text "address"
    t.string "payment_type"
    t.decimal "opening_balance"
    t.boolean "status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_vendors_on_created_at"
    t.index ["name"], name: "index_vendors_on_name"
    t.index ["status"], name: "index_vendors_on_status"
  end

  create_table "wallet_transactions", force: :cascade do |t|
    t.bigint "customer_wallet_id", null: false
    t.string "transaction_type"
    t.decimal "amount", precision: 10, scale: 2
    t.decimal "balance_after", precision: 10, scale: 2
    t.string "description"
    t.string "reference_number"
    t.json "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "booking_id"
    t.index ["booking_id"], name: "index_wallet_transactions_on_booking_id"
    t.index ["customer_wallet_id"], name: "index_wallet_transactions_on_customer_wallet_id"
    t.index ["reference_number"], name: "index_wallet_transactions_on_reference_number", unique: true
    t.index ["transaction_type"], name: "index_wallet_transactions_on_transaction_type"
    t.index ["customer_wallet_id", "created_at"], name: "index_wallet_transactions_on_customer_wallet_id_and_created_at"
  end

  create_table "wishlists", force: :cascade do |t|
    t.bigint "customer_id", null: false
    t.bigint "product_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["customer_id"], name: "index_wishlists_on_customer_id"
    t.index ["product_id"], name: "index_wishlists_on_product_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "booking_discounts", "bookings"
  add_foreign_key "booking_invoices", "bookings"
  add_foreign_key "booking_invoices", "customers"
  add_foreign_key "booking_schedules", "customers"
  add_foreign_key "booking_schedules", "products"
  add_foreign_key "bookings", "booking_schedules"
  add_foreign_key "bookings", "delivery_people"
  add_foreign_key "bookings", "franchises"
  add_foreign_key "bookings", "franchises", column: "delivery_franchise_id"
  add_foreign_key "bookings", "stores"
  add_foreign_key "bookings", "wallet_transactions"
  add_foreign_key "cash_deposits", "stores"
  add_foreign_key "cash_deposits", "users", column: "created_by_id"
  add_foreign_key "client_requests", "customers"
  add_foreign_key "client_requests", "users", column: "assignee_id"
  add_foreign_key "customer_addresses", "customers"
  add_foreign_key "customer_formats", "customers"
  add_foreign_key "customer_formats", "delivery_people"
  add_foreign_key "customer_formats", "products"
  add_foreign_key "customer_wallets", "customers"
  add_foreign_key "delivery_rules", "products"
  add_foreign_key "device_tokens", "customers"
  add_foreign_key "device_tokens", "delivery_people"
  add_foreign_key "expenses", "stores"
  add_foreign_key "expenses", "users", column: "created_by_id"
  add_foreign_key "franchise_withdrawal_request_bookings", "bookings"
  add_foreign_key "franchise_withdrawal_request_bookings", "franchise_withdrawal_requests"
  add_foreign_key "franchise_withdrawal_requests", "bookings"
  add_foreign_key "franchises", "users"
  add_foreign_key "invoice_items", "invoices"
  add_foreign_key "invoice_items", "milk_delivery_tasks"
  add_foreign_key "invoice_items", "products"
  add_foreign_key "milk_delivery_tasks", "customers"
  add_foreign_key "milk_delivery_tasks", "delivery_people"
  add_foreign_key "milk_delivery_tasks", "milk_subscriptions", column: "subscription_id"
  add_foreign_key "milk_delivery_tasks", "products"
  add_foreign_key "milk_subscriptions", "customers"
  add_foreign_key "milk_subscriptions", "delivery_people", name: "fk_milk_subscriptions_delivery_person"
  add_foreign_key "milk_subscriptions", "products"
  add_foreign_key "notes", "users", column: "created_by_user_id"
  add_foreign_key "notifications", "customers"
  add_foreign_key "pending_amounts", "customers"
  add_foreign_key "product_ratings", "customers"
  add_foreign_key "product_ratings", "products"
  add_foreign_key "product_ratings", "users"
  add_foreign_key "product_reviews", "customers"
  add_foreign_key "product_reviews", "products"
  add_foreign_key "product_reviews", "users"
  add_foreign_key "product_variants", "products"
  add_foreign_key "products", "categories"
  add_foreign_key "referrals", "affiliates"
  add_foreign_key "referrals", "customers"
  add_foreign_key "referrals", "customers", column: "referring_customer_id"
  add_foreign_key "sale_items", "bookings"
  add_foreign_key "sale_items", "products"
  add_foreign_key "sale_items", "stock_batches"
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "staff_attendances", "staff_members"
  add_foreign_key "staff_members", "stores"
  add_foreign_key "staff_payments", "staff_members"
  add_foreign_key "stock_batches", "product_variants"
  add_foreign_key "stock_batches", "products"
  add_foreign_key "stock_batches", "stores"
  add_foreign_key "stock_batches", "vendor_purchases"
  add_foreign_key "stock_batches", "vendors"
  add_foreign_key "stock_movements", "products"
  add_foreign_key "stock_transfers", "products"
  add_foreign_key "stock_transfers", "stores", column: "from_store_id"
  add_foreign_key "stock_transfers", "stores", column: "to_store_id"
  add_foreign_key "stock_transfers", "users", column: "approved_by_id"
  add_foreign_key "stock_transfers", "users", column: "requested_by_id"
  add_foreign_key "store_inventories", "product_variants"
  add_foreign_key "store_inventories", "products"
  add_foreign_key "store_inventories", "stores"
  add_foreign_key "subscription_templates", "customers"
  add_foreign_key "subscription_templates", "delivery_people"
  add_foreign_key "subscription_templates", "products"
  add_foreign_key "vendor_invoices", "vendor_purchases"
  add_foreign_key "vendor_payments", "vendor_purchases"
  add_foreign_key "vendor_payments", "vendors"
  add_foreign_key "vendor_purchase_items", "product_variants"
  add_foreign_key "vendor_purchase_items", "products"
  add_foreign_key "vendor_purchase_items", "vendor_purchases"
  add_foreign_key "vendor_purchases", "vendors"
  add_foreign_key "wallet_transactions", "bookings"
  add_foreign_key "wallet_transactions", "customer_wallets"
  add_foreign_key "wishlists", "customers"
  add_foreign_key "wishlists", "products"
end
