Rails.application.routes.draw do
  # Store Admin namespace — separate login area for store owners/managers
  namespace :store_admin do
    root 'dashboard#index'
    resources :bookings do
      member do
        patch :update_status
        patch :cancel
      end
      collection do
        get :search_products
        post :bulk_mark_paid
      end
    end
    resources :expenses
    resources :inventory, only: [:index, :new, :create] do
      collection do
        get :movements
        get :search_products
        get :adjust
        patch :update_adjustment
      end
    end
    resources :stock_transfers, only: [:index, :new, :create]
    resources :customers, only: [:index, :new, :create, :show]
    resources :staff_members do
      member do
        patch :toggle_status
      end
    end
    resources :staff_attendances, only: [:create, :destroy]
    resources :staff_payments, only: [:create, :destroy]
  end

  # Vendor invoice public view
  get '/vendor_invoice/:token', to: 'vendor_invoices#public_view', as: 'vendor_invoice_public'
  # Product Reviews
  resources :products, only: [:show] do
    resources :product_reviews, only: [:create, :update, :destroy] do
      member do
        patch :mark_helpful
      end
    end
  end

  resources :product_reviews, only: [:show]
  get "dashboard/index"
  devise_for :users, controllers: {
    sessions: 'users/sessions'
  }

  # Custom sign_out route to handle GET requests
  devise_scope :user do
    get '/users/sign_out' => 'users/sessions#destroy'
  end

  # Custom sessions for login
  resource :sessions, only: [:new, :create, :destroy]

  # User login routes
  namespace :user do
    get '/login', to: 'sessions#new'
    post '/login', to: 'sessions#create'
    delete '/logout', to: 'sessions#destroy'
  end

  # Root route - Marali Santhe website
  root 'home#index'

  # WhatsApp payment links for bookings (see PaymentLinkService)
  get 'pay/:token', to: 'payment_links#show', as: :payment_link
  post 'pay/:token', to: 'payment_links#create'
  get 'pay/:token/done', to: 'payment_links#done', as: :payment_link_done

  # Click / time-on-page beacon for Admin > Traffic Analytics (see TracksPageViews)
  post 't/e', to: 'traffic_events#create', as: :traffic_events

  # Guest checkout for the public storefront (no customer login required)
  namespace :storefront do
    resource :cart, only: [:show], controller: 'carts' do
      collection do
        post :add_item
        patch :update_item
        delete :remove_item
        delete :clear
      end
    end

    resource :checkout, only: [:show, :create], controller: 'checkout' do
      collection do
        get :confirmation
        get :check_pincode
      end
    end
  end

  # Public pages
  get 'adhika/privacy-policy', to: 'public_pages#adhika_privacy_policy'
  get 'adhika/account-deletion-policy', to: 'public_pages#adhika_account_deletion_policy'

  # Public invoices list (no authentication required)
  get '/invoices_public', to: 'public_invoices#index', as: 'public_invoices'
  get '/invoices_public/:token', to: 'public_invoices#show', as: 'public_invoice_by_token'
  patch '/invoices_public/:id/complete', to: 'public_invoices#complete', as: 'public_invoice_complete'
  delete '/invoices_public/:id', to: 'public_invoices#destroy', as: 'public_invoice_delete'

  # Test route for booking invoices controller
  get '/test_invoice', to: 'booking_invoices#test'

  # Public invoice view (no authentication required)
  get '/invoice/:token', to: 'booking_invoices#public_view', as: 'public_invoice'
  get '/invoice/:token/download', to: 'booking_invoices#public_download_pdf', as: 'public_invoice_download', defaults: { format: :pdf }

  # Public order tracking (no authentication required) — search a booking by its
  # booking ID and view status + invoice details. Linked from the "Track Order"
  # button on every public storefront theme.
  get '/track-order', to: 'order_tracking#index', as: 'track_order'
  get '/track-order/:booking_number', to: 'order_tracking#show', as: 'track_order_show',
      constraints: { booking_number: /[^\/]+/ }
  get '/track-order/:booking_number/invoice', to: 'order_tracking#invoice', as: 'track_order_invoice',
      constraints: { booking_number: /[^\/]+/ }

  # Dashboard
  get 'dashboard', to: 'dashboard#index'
  get 'dashboard/beautiful', to: 'dashboard#beautiful'
  get 'dashboard/ultra', to: 'dashboard#ultra'
  get 'dashboard/ecommerce', to: 'dashboard#ecommerce'
  get 'dashboard/modern', to: 'dashboard#modern'
  get 'dashboard/dummy', to: 'dashboard#dummy'
  get 'dashboard/stats', to: 'dashboard#stats'


  # API routes
  namespace :api do
    resources :cities, only: [:index]

    # Delivery validation APIs
    post 'delivery/check_product', to: 'delivery#check_product_delivery'
    post 'delivery/check_cart', to: 'delivery#check_cart_delivery'
    get 'delivery/available_pincodes/:product_id', to: 'delivery#available_pincodes'

    namespace :v1 do
      # Public API endpoints (no authentication required)
      get 'public/search_sub_agents', to: 'public#search_sub_agents'

      # Open API for other websites: catalog, booking and order status.
      # See docs/PUBLIC_API.md.
      namespace :public do
        match '*path', to: 'base#preflight', via: :options
        get 'brand', to: 'catalog#brand'
        get 'products', to: 'catalog#index'
        get 'products/:id', to: 'catalog#show', constraints: { id: /\d{1,9}/ }
        get 'delivery/:pincode', to: 'catalog#delivery', constraints: { pincode: /\d{6}/ }
        post 'bookings', to: 'bookings#create'
        get 'bookings/:booking_number', to: 'bookings#show'
        match '*path', to: 'base#not_found', via: :all
      end
    end
  end

  # Admin routes
  namespace :admin do
    # Bookings Management (Now handles complete order workflow)
    resources :bookings do
      member do
        get :generate_invoice
        post :generate_invoice
        post :convert_to_order
        get :invoice
        patch :update_status
        patch :cancel_order
        patch :mark_delivered
        patch :mark_completed
        patch :mark_fully_paid
        post :payment_link
        patch :approve_pre_booking
        patch :reject_pre_booking
        get :stage_transition
        get :manage_stage
        patch :process_stage_transition
        patch :update_stage
      end
      collection do
        get :search_products
        get :search_customers
        post :quick_create_customer
        get :scan_lookup
        get :realtime_data
        get :franchise_replenish_progress
        post :bulk_mark_paid
        # Status filters
        get :pending
        get :confirmed
        get :processing
        get :packed
        get :shipped
        get :out_for_delivery
        get :delivered
        get :completed
        get :cancelled
        get :returned
      end
    end

    # Orders Management
    resources :orders do
      member do
        patch :update_status
        patch :ship
        patch :deliver
        patch :cancel
        get :invoice
        get :tracking
      end
      collection do
        get :pending
        get :processing
        get :shipped
        get :delivered
        get :cancelled
      end
    end

    # Document management
    resources :documents do
      member do
        get :download
      end
    end

    # Nested document routes for different models
    resources :users do
      resources :documents, except: [:edit, :update]
    end


    resources :customers do
      resources :documents, except: [:edit, :update]
    end
    resources :payouts do
      member do
        patch :mark_as_paid
        patch :mark_as_processing
        patch :cancel_payout
        get :audit_trail
        get :flow_timeline
      end
      collection do
        get :commission_receipts
        post :auto_distribute
        get :reports
        get :summary
      end
    end

    # Commission Tracking System
    resources :commission_tracking, only: [:index, :show, :update] do
      member do
        patch :transfer_to_affiliate
        patch :transfer_to_ambassador
        patch :transfer_to_investor
        patch :transfer_company_expense
        patch :mark_main_agent_commission_received
        get :policy_breakdown
      end
      collection do
        get :dashboard
        get :modern_dashboard
        get :summary
        get :policy_search
        post :manual_transfer
      end
    end

    # Affiliate Payout System
    resources :affiliate_payouts, only: [:index, :show] do
      collection do
        post :mark_as_paid
        get :unpaid_data
      end
    end

    # Distributor Payout System
    resources :distributor_payouts, only: [:index, :show] do
      collection do
        post :mark_as_paid
        get :unpaid_data
      end
    end

    # Payout 2 System - Comprehensive Payout Management
    resources :payout2, only: [:index] do
      collection do
        patch :mark_as_paid
        get :commission_breakdown
      end
    end

    # Invoice System
    resources :invoices do
      member do
        patch :mark_as_paid
        get :download_pdf
        get :show_premium
        get :download_premium_pdf
      end
      collection do
        post :generate_invoice
        post :generate_bulk_invoices
        post :bulk_mark_as_paid
        post :partial_payment
        get :customers
        get :delivery_persons
        get :customers_by_delivery_person
        post :generate
      end
    end

    # Booking Invoice System
    resources :booking_invoices do
      member do
        patch :mark_paid
        get :download_pdf
      end
    end

    # Pending Amounts Management
    resources :pending_amounts, only: [:index, :create, :update, :destroy]

    # Notes Management - Payment Tracking
    resources :notes

    # Invoice Check Management
    get 'invoice_check', to: 'invoice_check#index', as: :invoice_check
    post 'invoice_check/check', to: 'invoice_check#check', as: :invoice_check_check
    post 'invoice_check/generate_invoice/:customer_id', to: 'invoice_check#generate_invoice', as: :invoice_check_generate

    # Users (Admins/Agents) management
    resources :users

    # Roles and Permissions management
    resources :roles do
      member do
        patch :toggle_status
        post :assign_users
      end
      collection do
        get :permissions_preview
      end
    end

    resources :permissions do
      member do
        # Individual permission management
      end
      collection do
        post :generate_defaults
        get :bulk_assign
        post :bulk_update
        get 'module/:module_name', action: :module_permissions, as: :module
      end
    end

    # Sub Agent management (legacy)
    resources :sub_agents do
      member do
        patch :toggle_status
        get :distributor
        get :documents
      end
      resources :sub_agent_documents, except: [:show, :index]
    end

    # Distributor management
    resources :distributors do
      member do
        patch :toggle_status
      end
    end

    # Investor management
    resources :investors do
      member do
        patch :toggle_status
      end
      resources :investor_documents, only: [:destroy]
    end

    # Customer management
    resources :customers do
      collection do
        get :export
        get :cities
        get :search_sub_agents
        delete :bulk_destroy
      end
      member do
        patch :toggle_status
        get :policy_chart
        get :trace_commission
        get :product_selection
        post :generate_password
      end
      resources :family_members
    end

    # Store management
    resources :stores do
      member do
        patch :toggle_status
        get :assign_admin
        patch :update_admin
        get :view_as_store_admin
      end
    end

    # Stock transfer management (admin approves/rejects)
    resources :stock_transfers, only: [:index, :show] do
      member do
        patch :approve
        patch :reject
      end
      collection do
        patch :approve_group
        patch :reject_group
        patch :bulk_approve
        patch :bulk_reject
        get :bulk_progress
        get :show_group
        get :group_items
      end
    end

    # Staff Payout Management
    resources :staff_members do
      member do
        patch :toggle_status
      end
    end
    resources :staff_attendances, only: [:create, :destroy] do
      collection do
        post :bulk_create
        post :bulk_mark_today
      end
    end
    resources :staff_payments, only: [:create, :destroy]

    # Customer Format Management
    resources :customer_formats do
      member do
        patch :toggle_status
      end
      collection do
        get :search_customers
        get :search_products
        get :search_delivery_people
        get :import_page
        post :import_from_master
      end
    end

    # Subscription Management
    resources :subscriptions do
      member do
        patch :toggle_status
        patch :pause_subscription
        patch :resume_subscription
        get :delivery_schedule
        post :generate_tasks
        get :daily_tasks
      end
      collection do
        get :active
        get :paused
        get :expired
        post :generate_all_daily_tasks
      end
    end

    # Subscription Templates Management
    resources :subscription_templates do
      member do
        patch :toggle_status
        post :apply_to_customer
      end
      collection do
        get :active
      end
    end

    # Milk Delivery Tasks Management
    resources :milk_delivery_tasks, only: [:update, :destroy] do
      member do
        patch :complete
        patch :cancel
        patch :pause
        patch :resume
      end
      collection do
        post :bulk_update
        post :bulk_complete
        post :bulk_delete
        post :bulk_cancel
      end
    end

    # Banner management
    resources :banners do
      member do
        patch :toggle_status
      end
      collection do
        post :upload_cloudinary_image
        post :upload_r2_image
        delete :delete_r2_image
      end
    end

    # Client Request management
    resources :client_requests do
      member do
        patch :update_status
        patch :mark_resolved
        post :add_response
      end
      collection do
        get :pending
        get :in_progress
        get :resolved
        get :closed
      end
    end

    # Referrals management
    resources :referrals do
      member do
        get :register
        patch :mark_registered
        patch :mark_converted
        patch :update_status
      end
      collection do
        get :analytics
        get :customer_referrals
        get :affiliate_referrals
      end
    end

    # Vendor management
    resources :vendors do
      member do
        patch :toggle_status
        patch :mark_paid
      end
      collection do
        post :bulk_mark_paid
      end
    end

    # Vendor Purchase management
    resources :vendor_purchases do
      member do
        get :complete_purchase
        patch :complete_purchase
        post :complete_purchase
        post :generate_invoice
        get :mark_as_paid
        patch :mark_as_paid
      end
      collection do
        get :batch_inventory
        post :bulk_mark_as_paid
        post :mark_batch_as_sold
        post :bulk_mark_batches_as_sold
      end
    end

    # Franchise management
    resources :franchises do
      collection do
        get :export
      end
      member do
        patch :toggle_status
        get :wallet
      end
    end


    # Agency/Broker management
    resources :agency_brokers

    # Broker management
    resources :brokers do
      member do
        patch :toggle_status
      end
      collection do
        get :search
      end
    end

    # Agency Code management
    resources :agency_codes do
      collection do
        get :search
        get :brokers_for_direct
        get :agents_for_broker
        get :all_agents
        get :companies_for_agent
        get :all_brokers
        get :companies_for_broker
        get :all_companies
        get :all_codes
        get :agents_for_code
      end
    end

    # Insurance companies
    resources :insurance_companies

    # Helpdesk management
    resources :helpdesk, path: 'helpdesk' do
      member do
        patch :update_status
        patch :assign_to
        patch :add_response
      end
      collection do
        get :analytics
        get :tickets
        get :knowledge_base
      end
    end

    # Client Requests management
    resources :client_requests do
      member do
        patch :update_status
        patch :assign_to
        patch :add_response
      end
      collection do
        get :pending
        get :in_progress
        get :resolved
        get :search
      end
    end

    # Leads management
    resources :leads do
      resources :documents, except: [:edit, :update]
      member do
        patch :convert_to_customer
        patch :create_policy
        patch :transfer_referral
        patch :advance_stage
        patch :go_back_stage
        patch :update_stage
        patch :convert_stage
        patch :mark_not_interested
        patch :close_lead
      end
      collection do
        get :export
        get :statistics
        patch :bulk_update_stage
        get :check_existing_customer
        get :search_sub_agents
      end
    end

    # Banner management
    resources :banners do
      member do
        patch :toggle_status
      end
    end

    # Store Analytics
    get 'store_analytics/comparison', to: 'store_analytics#comparison', as: 'store_analytics_comparison'
    get 'store_analytics/top_products', to: 'store_analytics#top_products', as: 'store_analytics_top_products'
    get 'store_analytics/peak_hours', to: 'store_analytics#peak_hours', as: 'store_analytics_peak_hours'
    get 'product_analysis', to: 'product_analysis#index', as: 'product_analysis'
    get 'traffic_analytics', to: 'traffic_analytics#index', as: 'traffic_analytics'
    get 'traffic_analytics/journey', to: 'traffic_analytics#journey', as: 'traffic_analytics_journey'
    get 'traffic_analytics/export', to: 'traffic_analytics#export', as: 'traffic_analytics_export'

    # POS: cash collected per shop, cash in hand, bank deposits
    get 'pos', to: 'pos#index', as: 'pos'
    get 'pos/cash_stock', to: 'pos#cash_stock', as: 'pos_cash_stock'
    post 'pos/deposits', to: 'pos#create_deposit', as: 'pos_deposits'
    delete 'pos/deposits/:id', to: 'pos#destroy_deposit', as: 'pos_deposit'

    # Store Financials
    get 'store_financials/vendor_tracking', to: 'store_financials#vendor_tracking', as: 'store_financials_vendor_tracking'
    get 'store_financials/commission', to: 'store_financials#commission', as: 'store_financials_commission'
    get 'store_financials/gst_report', to: 'store_financials#gst_report', as: 'store_financials_gst_report'

    # Reports
    get 'reports/commission', to: 'reports#commission'
    get 'reports/expired_insurance', to: 'reports#expired_insurance'
    get 'reports/payment_due', to: 'reports#payment_due'
    get 'reports/upcoming_renewal', to: 'reports#upcoming_renewal'
    get 'reports/upcoming_payment', to: 'reports#upcoming_payment'
    get 'reports/leads', to: 'reports#leads'
    get 'reports/sessions', to: 'reports#sessions'
    get 'reports/products', to: 'reports#products'
    get 'reports/customers', to: 'reports#customers'
    get 'reports/revenue', to: 'reports#revenue'
    get 'reports/inventory', to: 'reports#inventory'
    get 'reports/orders', to: 'reports#orders'
    get 'reports/financial', to: 'reports#financial'
    get 'reports/performance', to: 'reports#performance'
    get 'reports/enhanced_sales', to: 'reports#enhanced_sales'
    get 'reports/gstr1', to: 'reports#gstr1', as: 'reports_gstr1'
    get 'reports/product_sales', to: 'reports#product_sales', as: 'reports_product_sales'
    get 'reports/customer_bookings', to: 'reports#customer_bookings', as: 'reports_customer_bookings'

    # Returns & accounting: credit notes, debit notes, manual journals
    resources :credit_notes, only: [:index, :new, :create, :show] do
      collection { get :lookup_booking }
    end
    resources :debit_notes, only: [:index, :new, :create, :show] do
      collection { get :lookup_purchase }
    end
    resources :manual_journals do
      member do
        patch :publish
        patch :mark_draft
        get :clone
      end
    end
    resources :ledger_accounts, only: [:index, :show, :create, :update, :destroy] do
      member { patch :toggle_active }
    end
    # Accountant: Balance Sheet — bank-style register (sales receipts in, purchase receipts + manual journals out)
    get 'balance_sheet', to: 'balance_sheet#index', as: :balance_sheet
    # Accountant: Sales Receipts (auto-created when a booking is marked paid)
    resources :sales_receipts, only: [:index, :show, :new, :create] do
      collection { get :lookup_booking }
      member { patch :update_bank_info }
    end
    # Accountant: Purchase Receipts (auto-created with every vendor purchase)
    resources :purchase_receipts, only: [:index, :show, :new, :create] do
      member { patch :update_bank_info }
    end
    get 'reports/profit_loss',    to: 'reports#profit_loss',    as: 'reports_profit_loss'

    # Import Section
    resources :imports, only: [:index] do
      collection do
        get :customers_form
        get :sub_agents_form
        get :delivery_people_form
        get :products_form
        get :products_variant_form
        get :customer_subscriptions_form
        get :customer_daily_tasks_form
        get :download_template
        post :validate_csv
      end
    end

    # Import/Export
    post 'import/customers', to: 'imports#customers'
    post 'import/sub_agents', to: 'imports#sub_agents'
    post 'import/delivery_people', to: 'imports#delivery_people'
    post 'import/products', to: 'imports#products'
    post 'import/products_variants', to: 'imports#products_variants'
    post 'import/customer_subscriptions', to: 'imports#customer_subscriptions'
    post 'import/customer_daily_tasks', to: 'imports#customer_daily_tasks'
    post 'import/agencies', to: 'imports#agencies'

    # E-commerce Management
    resources :categories do
      member do
        patch :toggle_status
      end
      collection do
        get :search
      end
    end

    resources :products do
      member do
        patch :toggle_status
        post :bulk_action
        get :detail
        get :dependencies
        get :manage_images
        get :edit_variants
        patch :update_variants
        get :barcodes
        patch :update_barcode
        post :upload_main_image
        post :upload_additional_image
        delete :destroy_gallery_image
      end
      collection do
        get :search
        post :bulk_action
        post :bulk_update
        get :categories_for_select
        get :products_chart
        post :upload_cloudinary_image
        post :upload_r2_image
        delete :delete_r2_image
      end
    end

    get   'product-summary', to: 'product_summary#index',  as: 'product_summary'

    resources :product_splits, only: [:index]
    post 'product_splits/:product_id/transfer', to: 'product_splits#transfer', as: :product_split_transfer

    # QR Codes
    get 'qr_codes', to: 'qr_codes#index', as: :qr_codes
    get 'qr_codes/print', to: 'qr_codes#print', as: :print_qr_codes
    get 'qr_codes/lookup', to: 'qr_codes#lookup', as: :qr_codes_lookup

    # Coupons
    resources :coupons do
      member do
        patch :toggle_status
      end
      collection do
        post :validate_code
      end
    end

    # Customer Wallets
    resources :customer_wallets do
      member do
        post :add_money
        post :deduct_money
        get :transaction_history
      end
    end

    # Franchises
    resources :franchises do
      member do
        patch :toggle_status
        post :reset_password
      end
    end

    # Affiliates
    resources :affiliates do
      member do
        patch :toggle_status
        patch :reset_password
      end
    end

    # Affiliate withdrawal requests
    resources :affiliate_withdrawal_requests, only: [:index, :show] do
      member do
        patch :approve
        patch :reject
        patch :mark_paid
      end
    end

    # Franchise withdrawal requests
    resources :franchise_withdrawal_requests, only: [:index, :show] do
      member do
        patch :approve
        patch :reject
        patch :mark_paid
      end
    end

    # Franchise stock (product) requests — franchise asks for stock, admin
    # approves at a discount, which converts it into a wholesale Franchise
    # Booking and credits the franchise's own inventory ledger.
    resources :franchise_stock_requests, only: [:index, :show] do
      member do
        patch :approve
        patch :reject
      end
    end

    # Franchise returns — admin picks a franchise and products being sent
    # back to HQ; approving credits main-store stock and the franchise wallet.
    resources :franchise_returns, only: [:index, :new, :create, :show] do
      member do
        patch :approve
        patch :reject
      end
    end

    # Stock Movements Management
    resources :stock_movements, only: [:index, :show] do
      collection do
        get :summary
        get 'products/:product_id/movements', to: 'stock_movements#product_movements', as: :product_movements
      end
    end

    # Delivery People Management
    resources :delivery_people do
      member do
        patch :toggle_status
      end
      collection do
        post :bulk_action
      end
    end

    # Delivery Settings Management
    resources :delivery_settings, only: [:index, :new, :create, :update, :edit, :destroy] do
      collection do
        get :edit_pincode_charges
        patch :update_pincode_charges
      end
    end

    # Coupons Management
    resources :coupons do
      member do
        patch :toggle_status
      end
      collection do
        post :validate_code
      end
    end

    # Orders Management (Note: Bookings already defined above with full functionality)
    resources :orders

    # Settings namespace
    namespace :settings do
      resources :user_roles do
        member do
          patch :toggle_status
        end
      end

      # System settings (placeholder for future expansion)
      get :system, to: 'system#index'
      patch :system, to: 'system#update'
      put :system, to: 'system#update'
      get :preview_invoice_template, to: 'system#preview_invoice_template'
      post 'system/upload_logo', to: 'system#upload_logo', as: :system_upload_logo
      post 'system/upload_home_page_image', to: 'system#upload_home_page_image', as: :system_upload_home_page_image
      delete 'system/delete_home_page_image', to: 'system#delete_home_page_image', as: :system_delete_home_page_image
      post 'system/upload_gallery_image', to: 'system#upload_gallery_image', as: :system_upload_gallery_image
      delete 'system/delete_gallery_image', to: 'system#delete_gallery_image', as: :system_delete_gallery_image
      post 'system/upload_client3_hero_image', to: 'system#upload_client3_hero_image', as: :system_upload_client3_hero_image
      delete 'system/delete_client3_hero_image', to: 'system#delete_client3_hero_image', as: :system_delete_client3_hero_image
      post 'system/upload_client3_image', to: 'system#upload_client3_image', as: :system_upload_client3_image
    end

    # Mobile UI — lightweight mobile admin portal for phones
    get  'mobile-ui',                  to: 'mobile_ui#login',           as: 'mobile_ui_login'
    post 'mobile-ui/login',            to: 'mobile_ui#do_login',        as: 'mobile_ui_do_login'
    get  'mobile-ui/bookings',         to: 'mobile_ui#index',           as: 'mobile_ui_bookings'
    get  'mobile-ui/logout',           to: 'mobile_ui#logout',          as: 'mobile_ui_logout'
    get  'mobile-ui/new-booking',      to: 'mobile_ui#new_booking',     as: 'mobile_ui_new_booking'
    post 'mobile-ui/create-booking',   to: 'mobile_ui#create_booking',  as: 'mobile_ui_create_booking'
    get  'mobile-ui/new-customer',     to: 'mobile_ui#new_customer',    as: 'mobile_ui_new_customer'
    post 'mobile-ui/create-customer',  to: 'mobile_ui#create_customer', as: 'mobile_ui_create_customer'
    get  'mobile-ui/check-mobile',     to: 'mobile_ui#check_mobile',    as: 'mobile_ui_check_mobile'
    get  'mobile-ui/search-by-name',   to: 'mobile_ui#search_by_name',  as: 'mobile_ui_search_by_name'
    get  'mobile-ui/dashboard',        to: 'mobile_ui#dashboard',       as: 'mobile_ui_dashboard'
    get  'mobile-ui/invoice/:id',      to: 'mobile_ui#show_invoice',    as: 'mobile_ui_show_invoice'
    get  'mobile-ui/invoice/:id/edit', to: 'mobile_ui#edit_invoice',    as: 'mobile_ui_edit_invoice'
    get  'mobile-ui/price-list',       to: 'mobile_ui#price_list',      as: 'mobile_ui_price_list'
    get  'mobile-ui/vendors',              to: 'mobile_ui#vendors',                as: 'mobile_ui_vendors'
    get  'mobile-ui/vendors/new',          to: 'mobile_ui#new_vendor',             as: 'mobile_ui_new_vendor'
    post 'mobile-ui/vendors',              to: 'mobile_ui#create_vendor',          as: 'mobile_ui_create_vendor'
    patch 'mobile-ui/vendors/:id/toggle-status', to: 'mobile_ui#toggle_vendor_status', as: 'mobile_ui_toggle_vendor_status'
    get  'mobile-ui/vendor-purchases/new', to: 'mobile_ui#new_vendor_purchase',    as: 'mobile_ui_new_vendor_purchase'
    post 'mobile-ui/vendor-purchases',     to: 'mobile_ui#create_vendor_purchase', as: 'mobile_ui_create_vendor_purchase'

    # Pricing overview
    get 'pricing', to: 'pricing#index', as: :pricing
  end

  # Mobile API routes
  namespace :api do
    namespace :v1 do
      # Authentication APIs (Admin/Web)
      post 'auth/login', to: 'authentication#login'
      post 'auth/register', to: 'authentication#register'
      post 'auth/forgot_password', to: 'authentication#forgot_password'
      post 'auth/reset_password', to: 'authentication#reset_password'

      # Admin App APIs (admin@maralisanthe.com user only), served at both
      # /api/v1/admin and /api/v1/mobile/admin.
      concern :admin_app do
        get 'dashboard', to: 'dashboard#index'
        get 'all_data', to: 'all_data#index'
        get 'pricing', to: 'pricing#index'

        resources :bookings, only: [:index, :show, :create, :update] do
          collection do
            post :bulk_mark_paid
          end
          member do
            get :stage_options
            patch :update_stage
            patch :update_status
            patch :cancel
            patch :mark_delivered
            post :generate_invoice
          end
        end

        resources :products, only: [:index, :show, :create, :update, :destroy] do
          member do
            post :upload_image
            delete :remove_image
          end
        end

        resources :orders, only: [:index, :show] do
          member do
            patch :update_status
            patch :cancel
          end
        end

        resources :customers, only: [:index, :show] do
          member do
            patch :toggle_status
          end
        end

        # View-only
        resources :pending_amounts, only: [:index, :show]
        resources :stock, only: [:index, :show], controller: 'stock'

        resources :banners, only: [:index, :create]

        resources :vendors, only: [:index, :show, :create, :update, :destroy] do
          collection do
            post :bulk_mark_paid
          end
          member do
            patch :toggle_status
            patch :mark_paid
          end
        end
        resources :vendor_purchases, only: [:index, :show, :create, :update, :destroy] do
          collection do
            get :form_options
            get :products
            post :bulk_mark_paid
            get :batch_inventory
            post :mark_batches_sold
          end
          member do
            patch :complete
            patch :mark_paid
            post :generate_invoice
          end
        end
      end

      # Must stay above namespace :mobile, whose catch-all would swallow these.
      scope 'mobile/admin', module: :admin, as: :mobile_admin do
        concerns :admin_app
      end

      # Mobile API Routes
      namespace :mobile do
        # Mobile Authentication APIs
        post 'auth/login', to: 'authentication#login'
        post 'auth/register', to: 'authentication#register'
        post 'auth/forgot_password', to: 'authentication#forgot_password'
        post 'auth/reset_password',  to: 'authentication#reset_password'
        post 'auth/otp/request',     to: 'authentication#request_otp'
        post 'auth/otp/verify',      to: 'authentication#verify_otp'

        # E-commerce Module APIs
        get 'ecommerce/categories', to: 'ecommerce#categories'
        get 'ecommerce/categories/:id', to: 'ecommerce#category_details'
        get 'ecommerce/categories/:id/products', to: 'ecommerce#category_products'
        get 'ecommerce/products', to: 'ecommerce#products'
        get 'ecommerce/products/:id', to: 'ecommerce#product_details'
        get 'ecommerce/featured_products', to: 'ecommerce#featured_products'
        get 'ecommerce/search', to: 'ecommerce#search'
        post 'ecommerce/products/:id/check_delivery', to: 'ecommerce#check_delivery'
        post 'ecommerce/check_delivery', to: 'ecommerce#check_delivery_by_pincode'
        get 'ecommerce/filters', to: 'ecommerce#filters'
        get 'ecommerce/banners', to: 'ecommerce#banners'

        # Booking APIs
        post 'ecommerce/bookings', to: 'ecommerce#create_booking'
        get 'ecommerce/bookings', to: 'ecommerce#bookings'
        get 'ecommerce/bookings/:id/payment_status', to: 'ecommerce#payment_status'

        # Payment / Checkout APIs
        post 'ecommerce/checkout/cart_order', to: 'ecommerce#cart_order'
        post 'ecommerce/verify_payment', to: 'ecommerce#verify_payment'

        # Order APIs
        get 'ecommerce/orders', to: 'ecommerce#orders'
        get 'ecommerce/orders/:id', to: 'ecommerce#order_details'

        # Subscription APIs
        post 'ecommerce/subscriptions', to: 'ecommerce#create_subscription'
        get 'ecommerce/subscriptions', to: 'ecommerce#subscriptions'
        get 'ecommerce/subscriptions/:id', to: 'ecommerce#subscription_details'
        put 'ecommerce/subscriptions/:id/pause', to: 'ecommerce#pause_subscription'
        put 'ecommerce/subscriptions/:id/resume', to: 'ecommerce#resume_subscription'
        put 'ecommerce/subscriptions/:id/cancel', to: 'ecommerce#cancel_subscription'

        # Pincode & Delivery Validation APIs
        get 'ecommerce/delivery/check-pincode/:pincode', to: 'ecommerce#check_pincode'
        post 'ecommerce/delivery/validate', to: 'ecommerce#validate_delivery'
        post 'ecommerce/delivery/charges', to: 'ecommerce#delivery_charges'
        post 'ecommerce/location/save', to: 'ecommerce#save_location'

        # Delivery Person APIs
        get 'delivery/tasks/today', to: 'delivery#tasks_today'
        get 'delivery/tasks/:id', to: 'delivery#task_details'
        post 'delivery/tasks/:id/start', to: 'delivery#start_task'
        post 'delivery/tasks/:id/complete', to: 'delivery#complete_task'
        post 'delivery/tasks/:id/update_location', to: 'delivery#update_location'
        post 'delivery/bulk_mark_done', to: 'delivery#bulk_mark_done'
        post 'delivery/bulk_update', to: 'delivery#bulk_update'

        # Customer Profile APIs
        get 'ecommerce/profile', to: 'ecommerce#customer_profile'
        put 'ecommerce/profile', to: 'ecommerce#update_profile'

        # Customer Module APIs
        get 'customer/portfolio', to: 'customer#portfolio'
        get 'customer/upcoming_installments', to: 'customer#upcoming_installments'
        get 'customer/upcoming_renewals', to: 'customer#upcoming_renewals'
        get 'customer/wallet', to: 'customer#wallet'

        # Settings Module APIs
        get 'settings/profile', to: 'settings#profile'
        put 'settings/profile', to: 'settings#update_profile'
        post 'settings/change_password', to: 'settings#change_password'
        get 'settings/terms', to: 'settings#terms_and_conditions'
        get 'settings/contact', to: 'settings#contact_us'
        post 'settings/helpdesk', to: 'settings#helpdesk'

        # Agent Dashboard APIs
        get 'agent/dashboard', to: 'agent#dashboard'
        get 'agent/customers', to: 'agent#customers'
        post 'agent/customers', to: 'agent#add_customer'
        get 'agent/form_data', to: 'agent#form_data'
        get 'agent/insurance_companies', to: 'agent#insurance_companies'

        # Leads APIs
        get 'agent/leads', to: 'agent#leads'
        post 'agent/leads', to: 'agent#add_lead'

        # Commission Distribution APIs
        get 'agent/commission_distribution', to: 'agent#commission_distribution'
        get 'agent/commission_summary', to: 'agent#commission_summary'

        # Banner APIs
        get 'banners', to: 'banners#index'
        get 'banners/locations', to: 'banners#locations'
        get 'banners/:id', to: 'banners#show'
        post 'banners/:id/track_click', to: 'banners#track_click'

        # Catch-all for unmatched mobile API paths/wrong HTTP methods so they
        # return a clean 404 JSON response instead of raising an unhandled
        # ActionController::RoutingError (noisy backtrace in production logs).
        match '*unmatched', to: 'base#not_found', via: :all
      end

      namespace :admin do
        concerns :admin_app
      end

      # Sub Agent APIs
      resources :sub_agents do
        member do
          patch :toggle_status
        end
      end

      # Customer APIs
      resources :customers do
        member do
          patch :toggle_status
        end
      end

      # Client Requests APIs
      resources :client_requests do
        member do
          patch :transition_stage
          patch :assign_to_user
          patch :update_priority
          get :stage_history
        end
        collection do
          get :by_stage
          get :by_department
          get :overdue
          get :unassigned
          get :stage_statistics
        end
      end
    end

    # Business Settings
    resource :business_settings, only: [:show, :edit, :update]

    # Profile Management
    resource :profile, only: [:show, :edit, :update]

  end

  # Franchise routes
  namespace :franchise do
    # Authentication routes
    get '/login', to: 'sessions#new'
    post '/login', to: 'sessions#create'
    delete '/logout', to: 'sessions#destroy'
    # GET fallback for direct/bookmarked navigation to the logout URL (same
    # pattern as /users/sign_out and /customer/logout below).
    get '/logout', to: 'sessions#destroy'

    # Dashboard and main functionality
    root 'dashboard#index'
    get '/dashboard', to: 'dashboard#index'

    # Bookings management (same as admin)
    resources :bookings do
      member do
        get :generate_invoice
        post :generate_invoice
        post :convert_to_order
        get :invoice
        patch :update_status
        patch :cancel_order
        patch :mark_delivered
        patch :mark_completed
        get :stage_transition
        get :manage_stage
        patch :process_stage_transition
        patch :update_stage
        # GET fallback for direct/bookmarked navigation to the update_stage URL
        # (update_stage itself is PATCH-only, submitted by the manage_stage form).
        get :update_stage, to: redirect { |params, _req| "/franchise/bookings/#{params[:id]}/manage_stage" }
      end
      collection do
        get :search_products
        get :search_customers
        get :realtime_data
      end
    end

    # Profile
    resource :profile, only: [:show]

    # Franchise-wise inventory
    get '/inventory', to: 'inventory#index'

    # Deliveries assigned to this franchise
    resources :deliveries, only: [:index, :show] do
      member do
        patch :mark_delivered
        patch :mark_completed
      end
    end

    # Wallet and withdrawals
    get '/wallet', to: 'wallet#show'
    resources :withdrawal_requests, only: [:index, :new, :create]

    # Stock requests — franchise requests products from HQ; admin approval
    # credits them into this franchise's own inventory (see /inventory above).
    resources :stock_requests, only: [:index, :new, :create, :show]
  end

  # Affiliate routes
  namespace :affiliate do
    # Authentication routes
    get '/login', to: 'sessions#new'
    post '/login', to: 'sessions#create'
    delete '/logout', to: 'sessions#destroy'

    # Public self-registration
    get '/register', to: 'registrations#new'
    post '/register', to: 'registrations#create'

    # Dashboard and main functionality
    root 'dashboard#index'
    get '/dashboard', to: 'dashboard#index'

    # Wallet and withdrawals
    get '/wallet', to: 'wallet#show'
    resources :withdrawal_requests, only: [:index, :new, :create]

    # Referral management
    resources :referrals do
      collection do
        get :stats
      end
      member do
        patch :mark_registered
        patch :mark_converted
      end
    end

    # Quick refer action
    get '/refer', to: 'referrals#new'
    post '/refer', to: 'referrals#create'

    # Referral history
    get '/referral_history', to: 'referrals#index'

    # Bookings — affiliates can create bookings and view only their own
    resources :bookings, only: [:index, :show, :new, :create]
  end

  # Customer Web Application routes
  namespace :customer do
    # Authentication routes
    get '/login', to: 'sessions#new', as: 'login'
    post '/login', to: 'sessions#create'
    post '/login/otp/send',   to: 'sessions#send_otp',   as: 'login_otp_send'
    post '/login/otp/verify', to: 'sessions#verify_otp', as: 'login_otp_verify'
    delete '/logout', to: 'sessions#destroy', as: 'logout'
    get '/logout', to: 'sessions#logout_redirect'
    get '/register', to: 'registrations#new', as: 'register'
    post '/register', to: 'registrations#create'
    get '/forgot_password', to: 'passwords#new', as: 'forgot_password'
    post '/forgot_password', to: 'passwords#create'
    get '/reset_password', to: 'passwords#edit', as: 'reset_password'
    patch '/reset_password', to: 'passwords#update'

    # Dashboard and main functionality
    root 'dashboard#index'
    get '/dashboard', to: 'dashboard#index'

    # Product catalog
    resources :products, only: [:index, :show] do
      collection do
        get :search
        get :category
      end
    end

    # Categories
    resources :categories, only: [:index, :show]

    # Shopping cart
    resource :cart, only: [:show, :create, :update, :destroy] do
      collection do
        post :add_item
        patch :update_item
        delete :remove_item
        delete :clear
        post :verify_stock
      end
    end

    # Checkout
    resources :checkout, only: [:show, :create] do
      collection do
        get :address
        post :address
        get :payment
        post :payment
        get :confirmation
        post :cart_order
      end
    end

    # Customer addresses
    resources :addresses

    # Orders
    resources :orders, only: [:index, :show] do
      member do
        get :track
        get :invoice
      end
    end

    # Invoices
    resources :invoices, only: [:index, :show] do
      member do
        get :download
      end
    end

    # Subscriptions
    resources :subscriptions do
      member do
        patch :pause
        patch :resume
        patch :cancel
      end
    end

    # Profile management
    resource :profile, only: [:show, :edit, :update] do
      member do
        get :change_password
        patch :update_password
      end
    end

    # Wishlist
    resources :wishlists, only: [:index, :create, :destroy]

    # Shop functionality
    get 'shop', to: 'shop#index'
    get 'shop/success', to: 'shop#success', as: :shop_success
    get 'shop/category/:id', to: 'shop#category', as: :shop_category
    get 'shop/product/:id', to: 'shop#product', as: :shop_product
    post 'shop/create_booking', to: 'shop#create_booking', as: :create_booking_shop
    post 'shop/cart_order', to: 'shop#cart_order', as: :cart_order_shop
    get 'shop/check_delivery_pincode', to: 'shop#check_delivery_pincode', as: :check_delivery_pincode_shop
    get 'shop/stock_data', to: 'shop#stock_data', as: :stock_data_shop

    # Offers
    get 'offers', to: 'offers#index'

    # Support
    get 'support', to: 'support#index'

    # Referrals management
    resources :referrals, only: [:index, :show, :new, :create, :destroy] do
      collection do
        get :success
      end
    end

    # Client requests/support tickets
    resources :client_requests, only: [:index, :show, :new, :create]

    # Delivery Settings management
    resources :delivery_settings

  end

  # Payment Gateway routes
  resources :payment, only: [] do
    collection do
      post :create_order
      get :success
      get :failure
    end
  end

  # Razorpay checkout
  post '/razorpay/verify', to: 'razorpay#verify', as: :razorpay_verify
  get '/razorpay/return', to: 'razorpay#finish', as: :razorpay_return
  post '/razorpay/webhook', to: 'razorpay#webhook'

  # Cashfree webhook: only for payments already in progress at the switch
  post '/cashfree/webhook', to: 'cashfree#webhook'

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  get "up" => "rails/health#show", as: :rails_health_check

  # Installable app: the manifest and service worker must stay at the site root
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
end
