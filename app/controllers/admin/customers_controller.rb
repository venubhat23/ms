require 'set'

class Admin::CustomersController < Admin::ApplicationController
  include LocationData
  include ConfigurablePagination
  include CachePrefetch
  before_action :set_customer, only: [:show, :edit, :update, :destroy, :toggle_status, :policy_chart, :trace_commission, :product_selection, :generate_password]
  skip_before_action :ensure_admin, only: [:search_sub_agents]
  skip_before_action :authenticate_user!, only: [:search_sub_agents]
  skip_load_and_authorize_resource only: [:search_sub_agents]

  FILTER_PARAMS = %i[search customer_id status delivery_person_id].freeze

  # GET /admin/customers
  def index
    filters_key = FILTER_PARAMS.map { |p| "#{p}=#{params[p]}" }.join('&') +
                  "/gen=#{Customer.customer_list_cache_generation}"
    per_page = per_page_param

    # Stats don't depend on the page, so they're cached separately from the
    # listing below — paging through the same filtered set shouldn't force a
    # re-count of the same stats on every page.
    stats_cache_key = "admin_customers/stats/#{filters_key}"
    listing_cache_key = "admin_customers/index_listing/#{filters_key}/page=#{params[:page]}/per=#{per_page}"
    # All four cache reads on this page in one round trip instead of four.
    prefetch_cache(stats_cache_key, listing_cache_key,
                   'admin_customers/filter_customers', 'admin_customers/filter_delivery_people')
    @stats = prefetched_cache_fetch(stats_cache_key, expires_in: 1.minute) do
      compute_customer_stats
    end
    @total_customers       = @stats[:total_customers]
    @active_customers      = @stats[:active_customers]
    @new_this_month        = @stats[:new_this_month]
    @customers_with_orders = @stats[:customers_with_orders]

    # Full listing result (records + total_count) cached per exact filter/page
    # combination — the DB round trip is the expensive part here, not the
    # query itself, so a cache hit skips the connection entirely.
    cached_listing = prefetched_cache_read(listing_cache_key)

    if cached_listing
      @customers = Kaminari.paginate_array(cached_listing[:records], total_count: cached_listing[:total_count])
                           .page(params[:page]).per(per_page)
    else
      scope = apply_customer_filters(Customer.all, use_pg_search: true)
      # Force-load so the view's `.any?` and `.each` read the already-loaded
      # records instead of each firing their own round trip (EXISTS, then
      # SELECT) to the remote DB.
      @customers = paginate_records(scope.order(created_at: :desc)).load
      Rails.cache.write(listing_cache_key,
                        { records: @customers.to_a, total_count: @customers.total_count },
                        expires_in: 1.minute)
    end

    # "Select Customer" / "Select Delivery Person" filter dropdowns list every
    # customer/delivery person regardless of the current page's filters, so they're
    # cached independently of @customers (which was a full, unpaginated
    # Customer.order(...) query run directly in the view on every single request).
    @customer_filter_options = prefetched_cache_fetch('admin_customers/filter_customers', expires_in: 2.minutes) do
      Customer.select(:id, :first_name, :middle_name, :last_name, :email, :mobile)
              .order(:first_name, :last_name).to_a
    end

    @filter_delivery_people = prefetched_cache_fetch('admin_customers/filter_delivery_people', expires_in: 5.minutes) do
      defined?(DeliveryPerson) ? DeliveryPerson.active.order(:first_name, :last_name).to_a : []
    end

    # Handle AJAX requests
    respond_to do |format|
      format.html # Regular HTML request
      format.json { render json: { customers: @customers, stats: @stats } }
    end
  end

  # GET /admin/customers/1
  def show
    # Simple customer show page without insurance dependencies
    @all_policies = []
    @policies = []
    @family_members = []
    @uploaded_documents = []

    # Independent lookups the view needs — fired together on background
    # connections so their round trips to the remote DB overlap instead of
    # running one after another during render.
    @login_user_query = User.where(email: @customer.email).limit(1).load_async
    @bookings_count = @customer.bookings.async_count
    @orders_count = @customer.orders.async_count
    @booking_schedules_count = @customer.booking_schedules.async_count
    @recent_bookings = @customer.bookings.order(created_at: :desc).limit(5).load_async
  end

  # GET /admin/customers/:id/policy_chart
  def policy_chart
    # Get all policy types and their status for this customer
    @policy_status = {
      'Life Insurance' => {
        exists: LifeInsurance.exists?(customer_id: @customer.id),
        count: LifeInsurance.where(customer_id: @customer.id).count,
        icon: 'bi-shield-check',
        color: 'primary',
        policies: LifeInsurance.where(customer_id: @customer.id).includes(:customer)
      },
      'Motor Insurance' => {
        exists: MotorInsurance.exists?(customer_id: @customer.id),
        count: MotorInsurance.where(customer_id: @customer.id).count,
        icon: 'bi-car-front',
        color: 'warning',
        policies: MotorInsurance.where(customer_id: @customer.id).includes(:customer)
      },
      'Other Insurance' => {
        exists: defined?(OtherInsurance) && OtherInsurance.exists?(customer_id: @customer.id),
        count: defined?(OtherInsurance) ? OtherInsurance.where(customer_id: @customer.id).count : 0,
        icon: 'bi-grid-3x3',
        color: 'secondary',
        policies: defined?(OtherInsurance) ? OtherInsurance.where(customer_id: @customer.id).includes(:customer) : []
      }
    }

    # Calculate totals
    @total_policies = @policy_status.values.sum { |policy| policy[:count] }
    @policy_types_with_coverage = @policy_status.count { |_, policy| policy[:exists] }
    @coverage_percentage = @policy_types_with_coverage > 0 ? (@policy_types_with_coverage.to_f / @policy_status.keys.count * 100).round(1) : 0
  end

  # GET /admin/customers/:id/trace_commission
  def trace_commission
    # Load each insurance type once and derive opted/count/total_premium/
    # latest_policy from the loaded array, instead of 5 separate queries
    # (exists?, count, sum, order+last, and an unused `policies` relation)
    # per type — 3 types x 5 queries down to 3 queries total.
    life_policies = LifeInsurance.where(customer_id: @customer.id).to_a
    motor_policies = MotorInsurance.where(customer_id: @customer.id).to_a

    @policy_status = {
      'Life Insurance' => {
        opted: life_policies.any?,
        count: life_policies.size,
        icon: 'bi-shield-check',
        color: 'primary',
        total_premium: life_policies.sum { |p| p.total_premium || 0 },
        latest_policy: life_policies.max_by(&:created_at)
      },
      'Motor Insurance' => {
        opted: motor_policies.any?,
        count: motor_policies.size,
        icon: 'bi-car-front',
        color: 'warning',
        total_premium: motor_policies.sum { |p| p.total_premium || 0 },
        latest_policy: motor_policies.max_by(&:created_at)
      }
    }

    # Get comprehensive product status (handling cases where tables might not exist yet)
    @product_status = {}

    # Insurance Products
    @product_status['Life'] = @policy_status['Life Insurance'][:opted]
    @product_status['Motor'] = @policy_status['Motor Insurance'][:opted]
    @product_status['General'] = false # Placeholder for General Insurance
    @product_status['Travel Insurance'] = false # Placeholder for Travel Insurance

    # Investment Products (check if tables exist) — load the association once
    # and derive each type's existence in Ruby, instead of one .exists? query
    # per type (4 queries -> 1).
    investments = []
    begin
      investments = @customer.respond_to?(:investments) ? @customer.investments.to_a : []
    rescue
      investments = []
    end
    @product_status['Mutual Fund'] = investments.any? { |i| i.investment_type == 'Mutual Fund' }
    @product_status['Gold'] = investments.any? { |i| i.investment_type == 'Gold' }
    @product_status['NPS'] = investments.any? { |i| i.investment_type == 'NPS' }
    @product_status['Bonds'] = investments.any? { |i| i.investment_type == 'Bonds' }

    # Loan Products (3 queries -> 1)
    loans = []
    begin
      loans = @customer.respond_to?(:loans) ? @customer.loans.to_a : []
    rescue
      loans = []
    end
    @product_status['Personal'] = loans.any? { |l| l.loan_type == 'Personal' }
    @product_status['Home'] = loans.any? { |l| l.loan_type == 'Home' }
    @product_status['Business'] = loans.any? { |l| l.loan_type == 'Business' }

    # Tax Services
    tax_services = []
    begin
      tax_services = @customer.respond_to?(:tax_services) ? @customer.tax_services.to_a : []
    rescue
      tax_services = []
    end
    @product_status['ITR'] = tax_services.any? { |t| t.service_type == 'ITR Filing' }

    # Travel Services (2 queries -> 1)
    travel_packages = []
    begin
      travel_packages = @customer.respond_to?(:travel_packages) ? @customer.travel_packages.to_a : []
    rescue
      travel_packages = []
    end
    @product_status['Domestic'] = travel_packages.any? { |t| t.travel_type == 'Domestic' }
    @product_status['International'] = travel_packages.any? { |t| t.travel_type == 'International' }

    # Additional placeholder products for future expansion
    @product_status['Additional 1'] = false
    @product_status['Additional 2'] = false

    # Calculate comprehensive commission data based on all 17 products
    total_policies = 0
    total_premium = 0
    opted_count = @product_status.values.count(true)

    # Count actual policies and premiums from existing insurance types
    total_policies += @policy_status.values.sum { |policy| policy[:count] }
    total_premium += @policy_status.values.sum { |policy| policy[:total_premium] }

    # Add counts from other product types (when they have data) — reuse the
    # arrays already loaded above instead of re-querying count/sum per type.
    total_policies += investments.size
    total_premium += investments.sum { |i| i.investment_amount || 0 }

    total_policies += loans.size
    total_premium += loans.sum { |l| l.loan_amount || 0 }

    total_policies += tax_services.size
    total_premium += tax_services.sum { |t| t.amount || 0 }

    total_policies += travel_packages.size
    total_premium += travel_packages.sum { |t| t.package_amount || 0 }

    @commission_summary = {
      total_premium: total_premium,
      total_policies: total_policies,
      opted_count: opted_count,
      total_products: 17, # Total number of product types available
      coverage_percentage: (opted_count.to_f / 17 * 100).round(1)
    }

    # Get commission payouts for this customer's policies — loaded once
    # (.to_a) so the view's .any?/.each don't each re-issue their own query,
    # and the paid subset/total are precomputed here instead of the view
    # calling .where(status: 'paid') three separate times.
    @commission_payouts = CommissionPayout.joins(
      "LEFT JOIN life_insurances ON commission_payouts.policy_type = 'life' AND commission_payouts.policy_id = life_insurances.id
       LEFT JOIN motor_insurances ON commission_payouts.policy_type = 'motor' AND commission_payouts.policy_id = motor_insurances.id"
    ).where(
      "(commission_payouts.policy_type = 'life' AND life_insurances.customer_id = ?) OR
       (commission_payouts.policy_type = 'motor' AND motor_insurances.customer_id = ?)",
      @customer.id, @customer.id
    ).includes(:payout_audit_logs).to_a

    @paid_commission_payouts = @commission_payouts.select(&:paid?)
    @paid_commission_total = @paid_commission_payouts.sum { |p| p.payout_amount || 0 }
  end

  # GET /admin/customers/new
  def new
    @customer = Customer.new
    # status field removed - column doesn't exist in customers table
    @sub_agents = SubAgent.active.order(:first_name, :last_name)

    # If lead_id is provided, populate customer with lead data
    if params[:lead_id].present?
      @lead = Lead.find(params[:lead_id])

      # Basic information mapping
      # customer_type assignment removed - field doesn't exist in customers table
      @customer.email = @lead.email
      @customer.mobile = @lead.contact_number
      # address, city, state columns don't exist in customers table

      # Individual customer mapping
      if @lead.individual?
        @customer.first_name = @lead.first_name
        @customer.middle_name = @lead.middle_name
        @customer.last_name = @lead.last_name
        # Most other columns don't exist in customers table
      # Corporate customer mapping
      elsif @lead.corporate?
        # company_name column doesn't exist in customers table
        # Most other columns don't exist either
      else
        # Fallback for legacy data
        @customer.first_name = extract_first_name(@lead.name)
        @customer.last_name = extract_last_name(@lead.name)
      end

      # Most fields don't exist in customers table - removed assignments
    end
  end

  # GET /admin/customers/1/edit
  def edit
  end

  # POST /admin/customers
  def create
    # Extract password params separately before creating customer
    password = params[:customer][:password]
    password_confirmation = params[:customer][:password_confirmation]
    user_enter_password = params[:customer][:user_enter_password]

    @customer = Customer.new(customer_params)

    # Set the password attributes manually
    @customer.password = password
    @customer.password_confirmation = password_confirmation

    begin
      ActiveRecord::Base.transaction do
        if @customer.save
          # Update lead if customer was created from a lead (commented out until lead_id column exists)
          # if @customer.lead_id.present?
          #   lead = Lead.find_by(lead_id: @customer.lead_id)
          #   if lead
          #     lead.update!(
          #       current_stage: 'converted',
          #       converted_customer_id: @customer.id,
          #       stage_updated_at: Time.current
          #     )
          #   end
          # end

          # Always create User account for consistency with mobile API
          # Create User account - auto-generate password if not provided
          should_create_user = @customer.email.present? # Always create user if email exists

          if should_create_user
            if password.present? && password_confirmation.present?
              # Use provided password
              if password == password_confirmation
                generated_password = password
                User.create!(
                  first_name: @customer.first_name,
                  last_name: @customer.last_name,
                  middle_name: @customer.middle_name,
                  email: @customer.email,
                  mobile: @customer.mobile,
                  password: generated_password,
                  password_confirmation: generated_password,
                  user_type: 'customer',
                  address: @customer.address,
                  city: params[:customer][:city] || 'Unknown',
                  state: params[:customer][:state] || 'Unknown',
                  pincode: params[:customer][:pincode] || '000000',
                  country: 'India',  # Match mobile API default
                  status: true,
                  is_active: true,
                  is_verified: false
                )
                redirect_to admin_customer_path(@customer), notice: 'Customer and login account created successfully.'
              else
                @customer.destroy
                @customer.errors.add(:password_confirmation, "doesn't match Password")
                @sub_agents = SubAgent.active.order(:first_name, :last_name)
                render :new, status: :unprocessable_entity
                return
              end
            else
              # No password provided -> the shared customer default
              generated_password = Customer::DEFAULT_PASSWORD
              User.create!(
                first_name: @customer.first_name,
                last_name: @customer.last_name,
                middle_name: @customer.middle_name,
                email: @customer.email,
                mobile: @customer.mobile,
                password: generated_password,
                password_confirmation: generated_password,
                user_type: 'customer',
                address: @customer.address,
                city: params[:customer][:city] || 'Unknown',
                state: params[:customer][:state] || 'Unknown',
                pincode: params[:customer][:pincode] || '000000',
                country: 'India',  # Match mobile API default
                status: true,
                is_active: true,
                is_verified: false
              )
              # Store generated password in flash for display (in production, send via email/SMS)
              flash[:generated_password] = generated_password
              redirect_to admin_customer_path(@customer),
                         notice: "Customer created successfully. Default password: #{generated_password}"
            end
          else
            redirect_to admin_customer_path(@customer), notice: 'Customer was successfully created.'
          end
        else
          @sub_agents = SubAgent.active.order(:first_name, :last_name)
          render :new, status: :unprocessable_entity
        end
      end
    rescue => e
      @customer.errors.add(:base, "Failed to create login account: #{e.message}")
      @sub_agents = SubAgent.active.order(:first_name, :last_name)
      render :new, status: :unprocessable_entity
    end
  end

  # PATCH/PUT /admin/customers/1
  def update
    if @customer.update(customer_params)
      redirect_to admin_customer_path(@customer), notice: 'Customer was successfully updated.'
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /admin/customers/1
  def destroy
    customer_name = @customer.display_name

    begin
      ActiveRecord::Base.transaction do
        deleted_items = purge_customer!(@customer)

        success_message = "✅ Customer '#{customer_name}' has been permanently deleted!"
        if deleted_items.any?
          success_message += " Also removed: #{deleted_items.join(', ')}."
        end
        success_message += " This action cannot be undone."

        respond_to do |format|
          format.html { redirect_to admin_customers_path, notice: success_message }
          format.json { render json: { success: true, message: success_message } }
        end
      end
    rescue => e
      error_message = "❌ Failed to delete customer '#{customer_name}': #{e.message}"
      respond_to do |format|
        format.html { redirect_to admin_customers_path, alert: error_message }
        format.json { render json: { success: false, message: error_message } }
      end
    end
  end

  # DELETE /admin/customers/bulk_destroy
  # Each customer gets its own transaction, so one failure doesn't undo the rest.
  def bulk_destroy
    ids = Array(params[:customer_ids]).reject(&:blank?).map(&:to_i).uniq
    if ids.empty?
      redirect_to admin_customers_path, alert: 'No customers selected.' and return
    end

    deleted_names = []
    failed = []
    Customer.where(id: ids).find_each do |customer|
      name = customer.display_name
      begin
        ActiveRecord::Base.transaction { purge_customer!(customer) }
        deleted_names << name
      rescue => e
        failed << "#{name} (#{e.message})"
      end
    end

    if failed.any?
      message = "❌ Deleted #{deleted_names.size} customer(s). Failed to delete #{failed.size}: #{failed.join('; ')}"
      redirect_to admin_customers_path, alert: message
    else
      redirect_to admin_customers_path, notice: "✅ #{deleted_names.size} customer(s) have been permanently deleted! This action cannot be undone."
    end
  end

  # PATCH /admin/customers/1/toggle_status
  def toggle_status
    # Check if status column exists or use virtual attribute
    if @customer.respond_to?(:status)
      current_status = @customer.status.nil? ? true : @customer.status
      @customer.update(status: !current_status)
      status_text = @customer.status ? 'enabled' : 'disabled'

      respond_to do |format|
        format.html { redirect_back(fallback_location: edit_admin_customer_path(@customer), notice: "Customer has been #{status_text}.") }
        format.json { render json: { status: @customer.status, message: "Customer #{status_text}" } }
        format.js {
          render inline: "window.location.reload();"
        }
      end
    else
      redirect_to admin_customers_path, alert: "Status functionality requires database migration."
    end
  end

  # GET /admin/customers/export
  def export
    @customers = Customer.all

    # Apply same filters as index
    if params[:search].present?
      @customers = @customers.search_customers(params[:search])
    end

    # customer_type filtering removed - column doesn't exist in customers table

    case params[:status]
    when 'active'
      @customers = @customers.active
    when 'inactive'
      @customers = @customers.inactive
    end

    @customers = @customers.order(:created_at)

    respond_to do |format|
      format.csv do
        send_data generate_customers_csv(@customers), filename: "customers_#{Date.current}.csv"
      end
      # format.xlsx do
      #   send_data generate_customers_xlsx(@customers), filename: "customers_#{Date.current}.xlsx"
      # end
    end
  end

  # GET /admin/customers/:id/product_selection
  def product_selection
    # Available products for selection
    @products = [
      { name: 'Life Insurance', path: new_admin_life_insurance_path(customer_id: @customer.id), icon: 'shield-heart', description: 'Life coverage and financial security' },
      { name: 'Motor Insurance', path: new_admin_motor_insurance_path(customer_id: @customer.id), icon: 'car-front', description: 'Vehicle insurance coverage' },
      { name: 'Investment', path: '#', icon: 'graph-up', description: 'Investment opportunities and plans' },
      { name: 'Loans', path: '#', icon: 'cash-coin', description: 'Personal and business loan options' },
      { name: 'Tax Services', path: '#', icon: 'receipt', description: 'Tax planning and consultation' },
      { name: 'Travel Packages', path: '#', icon: 'airplane', description: 'Travel insurance and packages' }
    ]
  end

  # POST /admin/customers/:id/generate_password
  # Supports either an auto-generated password (default) or an admin-supplied
  # custom password via params[:password_mode] == 'custom'.
  def generate_password
    begin
      if params[:password_mode] == 'default'
        new_password = Customer::DEFAULT_PASSWORD
      elsif params[:password_mode] == 'custom'
        new_password = params[:custom_password].to_s
        confirmation = params[:custom_password_confirmation].to_s

        if new_password.length < 6
          redirect_to admin_customer_path(@customer), alert: 'Password must be at least 6 characters long.' and return
        end

        if new_password != confirmation
          redirect_to admin_customer_path(@customer), alert: 'Password and confirmation do not match.' and return
        end
      else
        new_password = Customer.generate_random_password
      end

      ActiveRecord::Base.transaction do
        # Update customer password — sets password_digest via has_secure_password
        # so authenticate() works with the new password regardless of prior state
        @customer.password              = new_password
        @customer.password_confirmation = new_password
        @customer.auto_generated_password = new_password
        @customer.save!

        # Sync to User (Devise) record if one exists, so both auth paths work
        user = User.find_by(email: @customer.email, user_type: 'customer')
        if user
          user.update!(
            password: new_password,
            password_confirmation: new_password
          )
          message = "Password reset and updated."
        else
          message = "Password reset."
        end

        respond_to do |format|
          format.html {
            redirect_to admin_customer_path(@customer),
            notice: "#{message} Password: #{new_password}"
          }
          format.json {
            render json: {
              success: true,
              message: message,
              password: new_password
            }
          }
        end
      end
    rescue => e
      respond_to do |format|
        format.html {
          redirect_to admin_customer_path(@customer),
          alert: "Failed to reset password: #{e.message}"
        }
        format.json {
          render json: {
            success: false,
            message: "Failed to reset password: #{e.message}"
          }
        }
      end
    end
  end

  # API endpoint for cities
  def cities
    state = params[:state]
    query = params[:query]

    # Return all cities for the selected state
    cities = LocationData.cities_for_state(state)

    render json: { cities: cities }
  end

  # API endpoint for searching sub agents (affiliates)
  def search_sub_agents
    query = params[:q] || params[:query]
    limit = params[:limit]&.to_i || 20
    affiliates = []

    if query.present? && query.strip.length >= 2
      # Search with query
      affiliates = SubAgent.active
                          .where("LOWER(first_name || ' ' || last_name) ILIKE ?", "%#{query.downcase}%")
                          .limit(limit)
                          .map { |agent| { id: agent.id, text: agent.display_name } }
    elsif query.blank? || query.strip.empty?
      # Return default affiliates when no search query (show recently active or all)
      affiliates = SubAgent.active
                          .order(:first_name, :last_name)
                          .limit([limit, 10].min) # Show max 10 when no search
                          .map { |agent| { id: agent.id, text: agent.display_name } }
    end

    render json: { results: affiliates }
  end

  private

  # Hard-deletes a customer and everything hanging off it (used by destroy and
  # bulk_destroy). Caller wraps it in a transaction. Returns what was removed.
  def purge_customer!(customer)
    # Delete associated records in proper order to avoid foreign key constraints
    deleted_items = []

    # 1. Delete milk delivery tasks (child of milk_subscriptions)
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('milk_delivery_tasks')
      tasks_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM milk_delivery_tasks WHERE customer_id = #{customer.id}").first['count'].to_i
      if tasks_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM milk_delivery_tasks WHERE customer_id = #{customer.id}")
        deleted_items << "#{tasks_count} delivery task(s)"
      end
    end

    # 2. Delete booking schedules (referenced by bookings and has customer_id)
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('booking_schedules')
      schedules_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM booking_schedules WHERE customer_id = #{customer.id}").first['count'].to_i
      if schedules_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM booking_schedules WHERE customer_id = #{customer.id}")
        deleted_items << "#{schedules_count} booking schedule(s)"
      end
    end

    # 3. Delete booking invoices
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('booking_invoices')
      booking_invoices_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM booking_invoices WHERE customer_id = #{customer.id}").first['count'].to_i
      if booking_invoices_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM booking_invoices WHERE customer_id = #{customer.id}")
        deleted_items << "#{booking_invoices_count} booking invoice(s)"
      end
    end

    # 4. Delete bookings
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('bookings')
      bookings_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM bookings WHERE customer_id = #{customer.id}").first['count'].to_i
      if bookings_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM bookings WHERE customer_id = #{customer.id}")
        deleted_items << "#{bookings_count} booking(s)"
      end
    end

    # 5. Delete orders
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('orders')
      orders_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM orders WHERE customer_id = #{customer.id}").first['count'].to_i
      if orders_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM orders WHERE customer_id = #{customer.id}")
        deleted_items << "#{orders_count} order(s)"
      end
    end

    # 6. Delete subscription templates
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('subscription_templates')
      templates_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM subscription_templates WHERE customer_id = #{customer.id}").first['count'].to_i
      if templates_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM subscription_templates WHERE customer_id = #{customer.id}")
        deleted_items << "#{templates_count} subscription template(s)"
      end
    end

    # 7. Delete customer formats
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('customer_formats')
      formats_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM customer_formats WHERE customer_id = #{customer.id}").first['count'].to_i
      if formats_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM customer_formats WHERE customer_id = #{customer.id}")
        deleted_items << "#{formats_count} customer format(s)"
      end
    end

    # 8. Delete milk subscriptions
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('milk_subscriptions')
      subscriptions_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM milk_subscriptions WHERE customer_id = #{customer.id}").first['count'].to_i
      if subscriptions_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM milk_subscriptions WHERE customer_id = #{customer.id}")
        deleted_items << "#{subscriptions_count} subscription(s)"
      end
    end

    # 9. Delete product reviews
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('product_reviews')
      reviews_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM product_reviews WHERE customer_id = #{customer.id}").first['count'].to_i
      if reviews_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM product_reviews WHERE customer_id = #{customer.id}")
        deleted_items << "#{reviews_count} product review(s)"
      end
    end

    # 10. Delete invoices
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('invoices')
      invoices_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM invoices WHERE customer_id = #{customer.id}").first['count'].to_i
      if invoices_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM invoices WHERE customer_id = #{customer.id}")
        deleted_items << "#{invoices_count} invoice(s)"
      end
    end

    # 11. Delete customer addresses
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('customer_addresses')
      addresses_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM customer_addresses WHERE customer_id = #{customer.id}").first['count'].to_i
      if addresses_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM customer_addresses WHERE customer_id = #{customer.id}")
        deleted_items << "#{addresses_count} address(es)"
      end
    end

    # 12. Delete wishlists
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('wishlists')
      wishlists_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM wishlists WHERE customer_id = #{customer.id}").first['count'].to_i
      if wishlists_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM wishlists WHERE customer_id = #{customer.id}")
        deleted_items << "#{wishlists_count} wishlist item(s)"
      end
    end

    # 15. Delete carts if exists
    if ActiveRecord::Base.connection.schema_cache.data_source_exists?('carts')
      carts_count = ActiveRecord::Base.connection.execute("SELECT COUNT(*) FROM carts WHERE customer_id = #{customer.id}").first['count'].to_i
      if carts_count > 0
        ActiveRecord::Base.connection.execute("DELETE FROM carts WHERE customer_id = #{customer.id}")
        deleted_items << "#{carts_count} cart(s)"
      end
    end

    # 16. Delete associated User account if exists
    # Match by mobile too — mobile-only signups and logins whose email differs
    # from the Customer's were left behind as orphans that block re-signup.
    login_ids = []
    login_ids += User.where(email: customer.email, user_type: 'customer').pluck(:id) if customer.email.present?
    login_ids += User.where(mobile: customer.mobile, user_type: 'customer').pluck(:id) if customer.mobile.present?
    if login_ids.any?
      User.where(id: login_ids.uniq).delete_all
      deleted_items << "user account"
    end

    # 17. Delete Active Storage attachments if any
    if customer.profile_image_attachment.present?
      customer.profile_image_attachment.purge
      deleted_items << "profile images"
    end

    # 18. Finally hard delete the customer using raw SQL to bypass all callbacks and associations
    ActiveRecord::Base.connection.execute("DELETE FROM customers WHERE id = #{customer.id}")
    # Raw SQL skips after_commit, so the cached index listing/pickers must be busted by hand
    customer.bust_customer_list_caches

    deleted_items
  end

  # Applies the index page's search/customer/status/delivery-person filters to
  # a scope. Shared between the listing (pg_search, for relevance ranking) and
  # the stats count (a plain ILIKE, since pg_search's ranking join breaks the
  # GROUP BY stats need) so the two can never drift out of sync with each other.
  def apply_customer_filters(scope, use_pg_search:)
    if params[:search].present?
      search_term = params[:search].strip
      if search_term.length >= 4
        scope = if use_pg_search
          scope.search_customers(search_term)
        else
          scope.where(
            "first_name ILIKE ? OR last_name ILIKE ? OR company_name ILIKE ? OR email ILIKE ? OR mobile ILIKE ? OR pan_number ILIKE ?",
            *(["%#{search_term}%"] * 6)
          )
        end
      elsif search_term.length > 0
        # Return empty result if search term is too short
        scope = scope.none
      end
    end

    scope = scope.where(id: params[:customer_id]) if params[:customer_id].present?

    case params[:status]
    when 'active'
      scope = scope.where(status: true) if Customer.column_names.include?('status')
    when 'inactive'
      scope = scope.where(status: false) if Customer.column_names.include?('status')
    end

    if params[:delivery_person_id].present? && defined?(DeliveryPerson)
      customer_ids = customer_ids_for_delivery_person(params[:delivery_person_id].to_i)
      scope = customer_ids.any? ? scope.where(id: customer_ids) : scope.none
    end

    scope
  end

  # Which customers are associated with a delivery person (via subscriptions,
  # subscription templates, delivery tasks, or bookings) — 4 raw round trips,
  # so cached per delivery person rather than re-run on every filtered request.
  def customer_ids_for_delivery_person(delivery_person_id)
    Rails.cache.fetch("admin_customers/delivery_person_customer_ids/#{delivery_person_id}", expires_in: 2.minutes) do
      customer_ids = Set.new

      if ActiveRecord::Base.connection.schema_cache.data_source_exists?('milk_subscriptions')
        customer_ids.merge(
          ActiveRecord::Base.connection.execute(
            "SELECT DISTINCT customer_id FROM milk_subscriptions WHERE delivery_person_id = #{delivery_person_id}"
          ).map { |row| row['customer_id'] }.compact
        )
      end

      if ActiveRecord::Base.connection.schema_cache.data_source_exists?('subscription_templates')
        customer_ids.merge(
          ActiveRecord::Base.connection.execute(
            "SELECT DISTINCT customer_id FROM subscription_templates WHERE delivery_person_id = #{delivery_person_id}"
          ).map { |row| row['customer_id'] }.compact
        )
      end

      if ActiveRecord::Base.connection.schema_cache.data_source_exists?('milk_delivery_tasks')
        customer_ids.merge(
          ActiveRecord::Base.connection.execute(
            "SELECT DISTINCT customer_id FROM milk_delivery_tasks WHERE delivery_person_id = #{delivery_person_id}"
          ).map { |row| row['customer_id'] }.compact
        )
      end

      if ActiveRecord::Base.connection.schema_cache.data_source_exists?('bookings')
        customer_ids.merge(
          ActiveRecord::Base.connection.execute(
            "SELECT DISTINCT customer_id FROM bookings WHERE delivery_person_id = #{delivery_person_id}"
          ).map { |row| row['customer_id'] }.compact
        )
      end

      customer_ids.to_a
    end
  end

  def compute_customer_stats
    scope = apply_customer_filters(Customer.all, use_pg_search: false)
    # Independent counts started together so their round trips overlap.
    status_counts = scope.group(:status).async_count
    new_this_month = scope.where(created_at: Time.current.beginning_of_month..Time.current.end_of_month).async_count
    customers_with_orders = scope.joins(:orders).distinct.async_count
    status_counts = status_counts.value
    {
      total_customers: status_counts.values.sum,
      active_customers: status_counts[true] || 0,
      new_this_month: new_this_month.value,
      customers_with_orders: customers_with_orders.value
    }
  end

  def set_customer
    @customer = Customer.find(params[:id]).preload_single_attachments
  end

  def customer_params
    # Only permit fields that actually exist in the customers table
    params.require(:customer).permit(
      :first_name, :last_name, :middle_name, :email, :mobile,
      :longitude, :latitude, :whatsapp_number, :auto_generated_password,
      :location_obtained_at, :location_accuracy, :password, :password_confirmation,
      :birth_date, :gender, :marital_status, :pan_no, :gst_no,
      :company_name, :occupation, :annual_income,
      :emergency_contact_name, :emergency_contact_number, :blood_group,
      :nationality, :preferred_language, :notes, :address, :location_link, :status,
      :personal_image, :house_image, profile_image: []
    )
  end

  def generate_customers_csv(customers)
    require 'csv'

    CSV.generate(headers: true) do |csv|
      csv << %w[
        ID FirstName MiddleName LastName Email Mobile
        WhatsappNumber Longitude Latitude LocationAccuracy LocationObtainedAt CreatedAt
      ]

      customers.find_each do |customer|
        csv << [
          customer.id,
          customer.first_name,
          customer.middle_name,
          customer.last_name,
          customer.email,
          customer.mobile,
          customer.whatsapp_number,
          customer.longitude,
          customer.latitude,
          customer.location_accuracy,
          customer.location_obtained_at,
          customer.created_at.strftime('%Y-%m-%d %H:%M:%S')
        ]
      end
    end
  end

  def generate_customers_xlsx(customers)
    require 'rubyXL'

    workbook = RubyXL::Workbook.new
    worksheet = workbook[0]
    worksheet.sheet_name = 'Customers'

    # Headers
    headers = %w[
      ID CustomerType FirstName LastName CompanyName Email Mobile
      Address State City Pincode BirthDate Gender Height Weight
      Education MaritalStatus Occupation JobName TypeOfDuty AnnualIncome
      PANNumber GSTNumber BirthPlace NomineeName NomineeRelation
      NomineeDOB Status AddedBy CreatedAt
    ]

    headers.each_with_index do |header, index|
      worksheet.add_cell(0, index, header)
      worksheet.sheet_data[0][index].change_font_bold(true)
    end

    # Data rows
    customers.each_with_index do |customer, row_index|
      row = row_index + 1
      data = [
        customer.id,
        customer.first_name,
        customer.last_name,
        customer.company_name,
        customer.email,
        customer.mobile,
        customer.address,
        customer.state,
        customer.city,
        customer.pincode,
        customer.birth_date,
        customer.gender&.humanize,
        customer.height,
        customer.weight,
        customer.education,
        customer.marital_status&.humanize,
        customer.occupation,
        customer.job_name,
        customer.type_of_duty,
        customer.annual_income,
        customer.pan_number,
        customer.gst_number,
        customer.birth_place,
        customer.nominee_name,
        customer.nominee_relation,
        customer.nominee_date_of_birth,
        customer.status? ? 'Active' : 'Inactive',
        customer.added_by&.humanize,
        customer.created_at.strftime('%Y-%m-%d %H:%M:%S')
      ]

      data.each_with_index do |value, col_index|
        worksheet.add_cell(row, col_index, value)
      end
    end

    workbook.stream.string
  end

  def extract_first_name(full_name)
    full_name.to_s.split(' ').first || 'Unknown'
  end

  def extract_last_name(full_name)
    names = full_name.to_s.split(' ')
    names.length > 1 ? names[1..-1].join(' ') : 'Unknown'
  end

  # Calculate age from birth date with detailed format (years and days)
  def calculate_age(birth_date)
    return '' unless birth_date

    today = Date.current

    # Calculate years
    years = today.year - birth_date.year

    # Calculate if birthday hasn't occurred this year yet
    if today.month < birth_date.month || (today.month == birth_date.month && today.day < birth_date.day)
      years -= 1
    end

    if years == 0
      # If less than a year old, calculate days from birth
      days = (today - birth_date).to_i
      "#{days} days"
    else
      # Calculate days since last birthday
      last_birthday = Date.new(today.year, birth_date.month, birth_date.day)
      if last_birthday > today
        last_birthday = Date.new(today.year - 1, birth_date.month, birth_date.day)
      end

      days = (today - last_birthday).to_i

      if days == 0
        "#{years} years"
      else
        "#{years} years, #{days} days"
      end
    end
  end
end