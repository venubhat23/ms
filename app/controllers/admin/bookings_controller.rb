class Admin::BookingsController < Admin::ApplicationController
  before_action :authenticate_user!
  before_action :set_booking, only: [:show, :edit, :update, :destroy, :generate_invoice, :invoice, :convert_to_order, :update_status, :cancel_order, :mark_delivered, :mark_completed, :mark_fully_paid, :payment_link, :manage_stage, :update_stage, :approve_pre_booking, :reject_pre_booking, :stage_transition, :process_stage_transition]

  LIST_STATE_PARAMS = %i[page search status period date_from date_to customer_id b2b booked_by affiliate_id category_id sort direction].freeze

  # Sortable index columns (header click → ?sort=key&direction=asc|desc).
  # Whitelisted so the param never reaches SQL directly. Status sorts by
  # workflow order (enum declaration order), not alphabetically.
  SORTABLE_COLUMNS = {
    'date' => 'bookings.created_at',
    'number' => 'bookings.booking_number',
    'customer' => 'bookings.customer_name',
    'amount' => 'bookings.total_amount',
    'payment' => 'bookings.payment_status',
    'status' => "CASE bookings.status #{Booking.statuses.values.each_with_index.map { |v, i| "WHEN '#{v}' THEN #{i}" }.join(' ')} END"
  }.freeze

  def index
    # Base scope (no includes — used for lightweight stat counting only)
    base_scope = current_user.franchise? ? Booking.where(user_id: current_user.id) : Booking.all
    franchise_scope_key = current_user.franchise? ? "franchise_#{current_user.id}" : 'all'

    # Bumped on every booking create/update/destroy (see
    # Booking#bust_admin_bookings_cache) so a booking change — a new booking,
    # a status move, a franchise delivery assignment — shows on this list
    # immediately instead of after the short cache TTL lapses.
    cache_gen = Booking.admin_bookings_cache_generation

    # Status counts only depend on franchise scope, not on the listing filters
    # below, so they're cached separately under a coarser key — a search/date/
    # category filter change shouldn't force a re-count of every status.
    status_counts_cache_key = "admin_bookings/status_counts/#{franchise_scope_key}/gen=#{cache_gen}"

    # SystemSetting is fronted by an in-process cache — no round trip.
    @per_page = SystemSetting.default_pagination_per_page

    # Full listing result (records + total_count) cached per exact filter/page/
    # franchise combination — the DB round trip is the expensive part here, not
    # the query itself, so a cached hit skips the connection entirely. Kept
    # short (1 min) since bookings are actively created/updated by staff.
    @period, @date_from, @date_to = date_filter
    # The resolved dates are part of the key, so "Today" can't serve yesterday's
    # list just after midnight.
    filters_key = LIST_STATE_PARAMS.map { |p| "#{p}=#{params[p]}" }.join('&') + "&days=#{@date_from}..#{@date_to}"
    listing_cache_key = "admin_bookings/index_listing/#{franchise_scope_key}/#{filters_key}/per=#{@per_page}/gen=#{cache_gen}"

    # Every cache entry this action needs, in ONE Solid Cache round trip
    # (each Rails.cache read is a query against the remote DB) instead of
    # five sequential reads. Misses fall back to their own fetch below.
    filter_keys = {
      categories: 'admin_bookings/filter_categories',
      affiliates: 'admin_bookings/filter_affiliates',
      customers: 'admin_bookings/filter_customers'
    }
    cached = Rails.cache.read_multi(status_counts_cache_key, listing_cache_key, *filter_keys.values)
    status_counts_cached = cached[status_counts_cache_key]

    # Single GROUP BY replaces 6 separate COUNT queries fired in the view.
    # Fired async (separate pooled connection) so its round trip overlaps
    # with the paginated listing query below instead of stacking after it —
    # the DB is remote, so every query round trip is ~200-400ms regardless
    # of complexity. Only kicked off on a cache miss.
    status_counts_promise = base_scope.group(:status).async_count unless status_counts_cached

    # Paginated listing with eager-loaded associations
    # user: :franchise avoids N+1 when booking.user.franchise.name is rendered
    # booking_items is intentionally excluded: the view only calls booking.booking_items.size
    # (item count), which reads the booking_items_count counter cache instead of
    # preloading every item row for every booking on the page.
    # delivery_person avoids N+1 when booking.delivery_person.full_name is rendered
    # One-row associations join into the listing query; each preload would be a
    # further round trip to the remote DB.
    listing_joins = [:customer, :store, :delivery_person, :delivery_franchise]
    listing_joins << :franchise unless current_user.franchise?

    @sort = SORTABLE_COLUMNS.key?(params[:sort]) ? params[:sort] : nil
    @direction = params[:direction] == 'asc' ? 'asc' : 'desc'
    ordered_scope = if @sort
                      base_scope.order(Arel.sql("#{SORTABLE_COLUMNS[@sort]} #{@direction.upcase} NULLS LAST, bookings.id #{@direction.upcase}"))
                    else
                      base_scope.recent
                    end

    @bookings = ordered_scope.eager_load(*listing_joins).preload(:booking_invoices, user: :franchise)

    if params[:search].present?
      # ILIKE so "pooja" finds "Pooja"; also match the linked customer's name and
      # the booked items' product names.
      term = "%#{ActiveRecord::Base.sanitize_sql_like(params[:search].strip)}%"
      @bookings = @bookings.where(
        "bookings.booking_number ILIKE :t OR bookings.customer_name ILIKE :t OR bookings.customer_email ILIKE :t " \
        "OR bookings.customer_phone ILIKE :t OR bookings.external_order_id ILIKE :t OR bookings.external_partner ILIKE :t " \
        "OR bookings.customer_id IN (SELECT id FROM customers WHERE CONCAT_WS(' ', first_name, last_name) ILIKE :t OR mobile ILIKE :t) " \
        "OR bookings.id IN (SELECT bi.booking_id FROM booking_items bi JOIN products p ON p.id = bi.product_id WHERE p.name ILIKE :t)",
        t: term
      )
    end

    if params[:status].present? && params[:status].strip != ''
      # The "Processing" and "Shipped" stat tiles above roll up multiple
      # statuses into one count (see index.html.erb), so their matching
      # dropdown filters pass a comma-separated list here to keep the
      # filtered result count consistent with the tile it corresponds to.
      @bookings = @bookings.where(status: params[:status].split(','))
    end

    # Whole days in the app's time zone (India), both ends included.
    @bookings = @bookings.where(created_at: @date_from.beginning_of_day..) if @date_from
    @bookings = @bookings.where(created_at: ..@date_to.end_of_day) if @date_to

    if params[:customer_id].present? && params[:customer_id].strip != ''
      @bookings = @bookings.where(customer_id: params[:customer_id])
    end

    if params[:b2b].present? && params[:b2b] == '1'
      @bookings = @bookings.where(is_b2b: true)
    end

    if params[:booked_by].present? && params[:booked_by].strip != ''
      @bookings = @bookings.where(booked_by: params[:booked_by])
    end

    if params[:affiliate_id].present? && params[:affiliate_id].strip != ''
      @bookings = @bookings.where(affiliate_id: params[:affiliate_id])
    end

    if params[:category_id].present? && params[:category_id].strip != ''
      # id IN (subquery) rather than joins + DISTINCT: Postgres rejects
      # SELECT DISTINCT with an ORDER BY expression (the status sort CASE).
      @bookings = @bookings.where(id: BookingItem.joins(:product).where(products: { category_id: params[:category_id] }).select(:booking_id))
    end

    # Dropdown lists missing from the cache are fetched side by side.
    filter_queries = {
      categories: Category.where(status: true).order(:display_order, :name),
      affiliates: Affiliate.where(status: true).order(:first_name, :last_name),
      customers: Customer.select(:id, :first_name, :middle_name, :last_name, :email, :mobile).order(:first_name, :last_name)
    }
    filter_queries.each { |name, query| query.load_async unless cached[filter_keys[name]] }

    cached_listing = cached[listing_cache_key]

    @bookings = @bookings.page(params[:page]).per(@per_page)
    # Kick off the listing query on its own pooled connection now, before we
    # block on the status_counts promise below, so both round trips overlap.
    @bookings.load_async unless cached_listing

    @categories = cached[filter_keys[:categories]] || Rails.cache.fetch(filter_keys[:categories], expires_in: 5.minutes) do
      filter_queries[:categories].to_a
    end
    @affiliates = cached[filter_keys[:affiliates]] || Rails.cache.fetch(filter_keys[:affiliates], expires_in: 5.minutes) do
      filter_queries[:affiliates].to_a
    end

    @status_counts = status_counts_cached || begin
      value = status_counts_promise.value
      Rails.cache.write(status_counts_cache_key, value, expires_in: 3.minutes)
      value
    end

    if cached_listing
      # .page(params[:page]), not .page(1): the cached array is already just this
      # page's slice, but Kaminari still needs the real page number to compute
      # the correct offset_value/current_page for the "Showing X-Y of Z" display
      # and pagination widget. PaginatableArray only re-slices when total_count
      # <= array.length, so passing the true page here does NOT re-slice away
      # our already-correct cached records — it just fixes the metadata.
      @bookings = Kaminari.paginate_array(cached_listing[:records], total_count: cached_listing[:total_count])
                           .page(params[:page]).per(@per_page)
    else
      # Reuse the status_counts GROUP BY (already fetched above) instead of firing a
      # second COUNT(*) round trip when no filter narrows the result set. Kaminari
      # memoizes total_count in this ivar on first access, so pre-seeding it here
      # short-circuits every later .total_count call (result count, pagination widget).
      @bookings.instance_variable_set(:@total_count, @status_counts.values.sum) unless filters_applied?

      records = @bookings.to_a
      total_count = @bookings.total_count
      Rails.cache.write(listing_cache_key, { records: records, total_count: total_count }, expires_in: 1.minute)
      @bookings = Kaminari.paginate_array(records, total_count: total_count).page(params[:page]).per(@per_page)
    end

    # Pre-populate memoized @associated_invoice on each loaded booking to nil so
    # has_invoice? / invoice_link_path / display_invoice_number never fire a
    # per-booking LIKE query; the index only needs booking_invoices (eager-loaded above).
    @bookings.each { |b| b.instance_variable_set(:@associated_invoice, nil) }

    # Regular-price total for each Franchise Booking on this page, for the
    # strikethrough shown next to its actual (wholesale) total — batched into
    # one query across every franchise-wholesale booking on the page instead
    # of calling Booking#franchise_regular_total per row, which would each
    # fire their own booking_items/product queries against the remote DB.
    franchise_booking_ids = @bookings.select(&:franchise_wholesale_pricing?).map(&:id)
    @franchise_regular_totals = if franchise_booking_ids.any?
      BookingItem.where(booking_id: franchise_booking_ids).includes(:product, :product_variant)
                 .group_by(&:booking_id)
                 .transform_values { |items| Booking.franchise_regular_total_for_items(items) }
    else
      {}
    end

    @customers = cached[filter_keys[:customers]] || Rails.cache.fetch(filter_keys[:customers], expires_in: 2.minutes) do
      filter_queries[:customers].to_a
    end
  end

  # GET /admin/bookings/scan_lookup?code=T00663 — item for a scanned label.
  # A code mapped to a product that has several variants returns all of them,
  # so the booking page can ask which pack it is.
  def scan_lookup
    code = ProductBarcodeService.normalize(params[:code])
    product, variant = ProductBarcodeService.find(code)

    if product.nil?
      return render json: { message: "No product is mapped to #{code.presence || 'this code'}." }, status: :not_found
    end
    unless product.active?
      return render json: { message: "#{product.name} is not active." }, status: :unprocessable_entity
    end

    variants = product.has_multiple_quantities? ? product.sorted_variants : []
    variants = [variant] if variant && variants.include?(variant)
    items = variants.any? ? variants.map { |v| scan_item(product, v) } : [scan_item(product)]
    render json: { items: items }
  end

  def new
    @booking = Booking.new
    @booking.booking_items.build

    load_new_form_data
  end

  def create
    @booking = Booking.new(booking_params.except(:discount_amount, :coupon_code))
    @booking.user = current_user

    # B2B bookings must carry the buyer's GSTIN. Checked before anything is
    # created (e.g. a new Customer) so a rejected form leaves no side effects.
    if @booking.is_b2b? && Booking.column_names.include?('customer_gstin') && !Booking.valid_gstin?(@booking.customer_gstin)
      @booking.errors.add(:customer_gstin, @booking.customer_gstin.blank? ? 'is required for a B2B booking' : 'is not valid — it must be 15 characters, e.g. 29ABCDE1234F1Z5')
      load_new_form_data
      flash.now[:alert] = "GSTIN #{@booking.errors[:customer_gstin].first}"
      render :new, status: :unprocessable_entity
      return
    end

    # Admin bookings sell like franchise self-service bookings: never blocked by
    # "out of stock". BookingItem#reduce_product_stock pushes the batch (and the
    # denormalized products.stock) negative for the unmet shortfall instead of
    # refusing to save. See Booking#skip_stock_check.
    @booking.skip_stock_check = true

    # Auto-set franchise_id for franchise users
    if current_user.franchise?
      @booking.franchise_id = current_user.franchise&.id
      @booking.booked_by = 'franchise'
    else
      @booking.booked_by = 'admin'
    end

    # Only set booking_date to current time if not provided in params
    @booking.booking_date = @booking.booking_date.present? ? @booking.booking_date : Time.current

    # No customer picked from search/quick-add: the admin explicitly chose
    # "Create New Customer & Complete Booking" (customer_mode=create_customer)
    # over "Complete Booking (Walk-in Customer)" (customer_mode=walkin, or
    # any other value — walk-in stays the default so the booking still saves
    # with no linked Customer if this param is ever missing). Franchise
    # bookings never reach here with customer_mode=create_customer, since
    # they submit via the single button, which sends no customer_mode at
    # all. Look up by mobile first: Customer#mobile is unique, so
    # re-submitting with a phone that already exists must link to it, not
    # fail creation outright.
    @new_customer_created = false
    if @booking.customer_id.blank? && @booking.franchise_id.blank? && @booking.customer_phone.present? && params[:customer_mode] == 'create_customer'
      customer = Customer.find_by(mobile: @booking.customer_phone)

      if customer.nil?
        first_name, *rest = @booking.customer_name.to_s.strip.split(/\s+/)
        customer = Customer.new(
          first_name: first_name.presence || @booking.customer_name,
          last_name: rest.join(' '),
          mobile: @booking.customer_phone,
          email: @booking.customer_email
        )

        if customer.save
          @new_customer_created = true
        else
          load_new_form_data
          flash.now[:alert] = "Could not create customer: #{customer.errors.full_messages.to_sentence}"
          render :new, status: :unprocessable_entity
          return
        end
      end

      @booking.customer_id = customer.id
    end

    # Manual/franchise-wholesale/coupon discounts are all computed together
    # here (never trusted from the client beyond raw inputs) and folded into
    # discount_amount so the standard total calculation picks them up. See
    # BookingDiscountService for the shared logic reused by #update.
    discount_result = BookingDiscountService.compute(
      booking: @booking,
      manual_discount_param: params.dig(:booking, :discount_amount),
      coupon_code_param: params.dig(:booking, :coupon_code)
    )

    if discount_result.error?
      @booking.errors.add(discount_result.error_field, discount_result.error_message)
      load_new_form_data
      flash.now[:alert] = @booking.errors.full_messages.join(', ')
      render :new, status: :unprocessable_entity
      return
    end

    # Captured before assignment (always nil here — a new booking never has
    # a prior coupon) so the increment_usage! guard below can use the exact
    # same before/after comparison as #update, where it's not always nil.
    coupon_id_before_discount_compute = @booking.coupon_id

    @booking.discount_amount = discount_result.discount_amount
    @booking.franchise_discount_amount = discount_result.franchise_discount_amount
    @booking.coupon_id = discount_result.coupon&.id
    @booking.coupon_code = discount_result.coupon&.code
    @booking.coupon_discount_amount = discount_result.coupon_discount_amount

    # Store payment status value for after save (to avoid enum conflicts during validation)
    @payment_status_from_form = params[:booking][:payment_status]
    Rails.logger.info "Payment status from form: #{@payment_status_from_form}"

    # Validate stock availability before saving
    unless validate_stock_availability(@booking)
      load_new_form_data
      render :new, status: :unprocessable_entity
      return
    end

    if @booking.save
      # Calculate totals after saving
      @booking.calculate_totals

      # Set payment status after initial save (to avoid enum conflicts)
      if @payment_status_from_form == 'paid'
        @booking.payment_status = :paid
      elsif @payment_status_from_form == 'partially_paid'
        @booking.payment_status = :partially_paid
      else
        @booking.payment_status = :unpaid
      end

      # Save again to persist the calculated totals and payment status
      @booking.save!

      # Rebuild the discount ledger from the just-computed breakdown now that
      # the booking has a persisted id.
      @booking.booking_discounts.destroy_all
      discount_result.rows.each { |row| @booking.booking_discounts.create!(row) }

      # Tag the coupon as used now that the booking is confirmed persisted.
      # Guarded against the pre-computation coupon_id so re-saving an
      # already-coupled booking (see #update) never double-counts usage
      # against the coupon's usage_limit.
      if @booking.coupon_id.present? && @booking.coupon_id != coupon_id_before_discount_compute
        @booking.coupon.increment_usage!
      end

      # Log the calculated totals for debugging
      Rails.logger.info "Booking totals - Subtotal: #{@booking.subtotal}, Tax: #{@booking.tax_amount}, Discount: #{@booking.discount_amount}, Total: #{@booking.total_amount}"
      Rails.logger.info "Final payment status after save: #{@booking.payment_status}"

      # Generate the invoice immediately, regardless of payment status —
      # the invoice's own payment_status mirrors the booking's (paid vs unpaid).
      invoice_notice = ""
      begin
        invoice = generate_immediate_invoice_for_booking(@booking)
        if invoice
          invoice_notice = " Invoice ##{invoice.invoice_number} generated (#{@booking.payment_status_paid? ? 'paid' : 'unpaid'})."
        end
      rescue => e
        Rails.logger.error "Failed to generate immediate invoice for booking ##{@booking.id}: #{e.message}"
        invoice_notice = " Note: Invoice generation failed."
      end

      # Convert to order if payment is received
      if @booking.payment_status_paid? && params[:create_order] == '1'
        @booking.convert_to_order!
      end

      success_headline = @new_customer_created ? "🎉 New customer created and booking completed successfully!" : "✅ Booking completed successfully!"
      redirect_to admin_booking_path(@booking), notice: "#{success_headline}#{invoice_notice}"
    else
      Rails.logger.error "Booking creation failed: #{@booking.errors.full_messages.join(', ')}"
      Rails.logger.error "Booking items errors: #{@booking.booking_items.map(&:errors).map(&:full_messages).flatten.join(', ')}"

      load_new_form_data
      flash.now[:alert] = @booking.errors.full_messages.join(', ')
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @list_state = list_state_params
    # One JOIN query for items + product + category + images instead of one
    # round trip per association level.
    @booking_items = @booking.booking_items
                             .eager_load(:product_variant, product: [:category, { image_attachment: :blob }, { additional_images_attachments: :blob }])
                             .preload(product: :product_variants) # display_variant's price fallback
                             .order('booking_items.id').load_async
  end

  def edit
    @list_state = list_state_params
    @products = Product.active
                       .select(:id, :name, :price, :gst_enabled, :gst_percentage,
                               :cgst_percentage, :sgst_percentage, :igst_percentage,
                               :unit_type, :hsn_code)
                       .includes(:product_variants)
                       .order(:name)
  end

  def update
    @list_state = list_state_params

    # Same oversell rule as #create — edits are never blocked by stock either.
    @booking.skip_stock_check = true

    unless validate_stock_availability(@booking, is_update: true)
      @products = Product.active
                         .select(:id, :name, :price, :gst_enabled, :gst_percentage,
                                 :cgst_percentage, :sgst_percentage, :igst_percentage,
                                 :unit_type, :hsn_code)
                         .includes(:product_variants)
                         .order(:name)
      render :edit, status: :unprocessable_entity
      return
    end

    @booking.assign_attributes(booking_params.except(:discount_amount, :coupon_code))

    # Recompute manual/franchise/coupon discounts the same way #create does
    # (see BookingDiscountService) — previously #update trusted the client's
    # discount_amount outright and never recomputed franchise/coupon at all,
    # so an edited booking's discounts could silently go stale.
    coupon_id_before_discount_compute = @booking.coupon_id
    discount_result = BookingDiscountService.compute(
      booking: @booking,
      manual_discount_param: params.dig(:booking, :discount_amount),
      coupon_code_param: params.dig(:booking, :coupon_code)
    )

    if discount_result.error?
      @booking.errors.add(discount_result.error_field, discount_result.error_message)
      @products = Product.active
                         .select(:id, :name, :price, :gst_enabled, :gst_percentage,
                                 :cgst_percentage, :sgst_percentage, :igst_percentage,
                                 :unit_type, :hsn_code)
                         .includes(:product_variants)
                         .order(:name)
      flash.now[:alert] = @booking.errors.full_messages.join(', ')
      render :edit, status: :unprocessable_entity
      return
    end

    @booking.discount_amount = discount_result.discount_amount
    @booking.franchise_discount_amount = discount_result.franchise_discount_amount
    @booking.coupon_id = discount_result.coupon&.id
    @booking.coupon_code = discount_result.coupon&.code
    @booking.coupon_discount_amount = discount_result.coupon_discount_amount

    if @booking.save
      @booking.booking_discounts.destroy_all
      discount_result.rows.each { |row| @booking.booking_discounts.create!(row) }

      if @booking.coupon_id.present? && @booking.coupon_id != coupon_id_before_discount_compute
        @booking.coupon.increment_usage!
      end

      redirect_to admin_bookings_path(@list_state), notice: 'Booking updated successfully!'
    else
      @products = Product.active
                         .select(:id, :name, :price, :gst_enabled, :gst_percentage,
                                 :cgst_percentage, :sgst_percentage, :igst_percentage,
                                 :unit_type, :hsn_code)
                         .includes(:product_variants)
                         .order(:name)
      render :edit
    end
  end

  def destroy
    begin
      # Check for associated orders (if enabled)
      if @booking.respond_to?(:order) && @booking.order.present?
        redirect_to admin_bookings_path(list_state_params), alert: 'Cannot delete booking with associated order.'
        return
      end

      # Store booking info for confirmation message
      booking_number = @booking.booking_number
      customer_name = @booking.customer&.display_name || 'Unknown'

      # Log the deletion for audit purposes
      Rails.logger.info "Deleting booking #{booking_number} (ID: #{@booking.id}) for customer #{customer_name} by user #{current_user&.email || 'Unknown'}"

      # Also clean up any regular Invoice records that might reference this booking
      if defined?(Invoice)
        related_invoices = Invoice.where("invoice_items.description LIKE ?", "%#{booking_number}%")
                                  .joins(:invoice_items)
        if related_invoices.any?
          Rails.logger.info "Found #{related_invoices.count} invoice(s) with items referencing booking #{booking_number}"
          related_invoices.each do |invoice|
            # Only delete invoice items that reference this booking
            invoice.invoice_items.where("description LIKE ?", "%#{booking_number}%").destroy_all
            # Delete the entire invoice if it has no items left
            if invoice.invoice_items.count == 0
              Rails.logger.info "Deleting empty invoice #{invoice.invoice_number} after removing booking items"
              invoice.destroy
            end
          end
        end
      end

      # Delete the booking (will cascade delete all associated records due to dependent: :destroy)
      @booking.destroy!

      # Log successful deletion
      Rails.logger.info "Successfully deleted booking #{booking_number} and all associated records"

      redirect_to admin_bookings_path(list_state_params), notice: "Booking #{booking_number} for #{customer_name} has been permanently deleted along with all associated records."
    rescue => e
      # Log the error
      Rails.logger.error "Failed to delete booking #{@booking.booking_number} (ID: #{@booking.id}): #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      # Provide user-friendly error message
      redirect_to admin_bookings_path(list_state_params), alert: "Failed to delete booking: #{e.message}. Please try again or contact support if the issue persists."
    end
  end

  def generate_invoice
    if @booking.has_invoice?
      redirect_to admin_booking_path(@booking, list_state_params), notice: 'Invoice already generated.'
      return
    end

    invoice = generate_immediate_invoice_for_booking(@booking)
    if invoice
      redirect_to admin_booking_path(@booking, list_state_params), notice: "Invoice ##{invoice.invoice_number} generated successfully."
    else
      redirect_to admin_booking_path(@booking, list_state_params), alert: 'Failed to generate invoice. Please check the booking has items and try again.'
    end
  end

  def invoice
    @booking_items = @booking.booking_items.includes(:product_variant, product: :product_variants)
    respond_to do |format|
      format.html { render template: 'admin/bookings/invoice', layout: 'invoice' }
      format.pdf do
        pdf = WickedPdf.new.pdf_from_string(
          render_to_string('admin/bookings/invoice', formats: [:html], layout: 'invoice_pdf'),
          page_size: 'A4',
          margin: {
            top: '0.75in',
            bottom: '0.75in',
            left: '0.75in',
            right: '0.75in'
          },
          dpi: 300,
          encoding: 'UTF-8',
          disable_smart_shrinking: true,
          print_media_type: true,
          orientation: 'Portrait',
          header: {
            html: {
              content: render_to_string(partial: 'shared/pdf_header', formats: [:html])
            }
          },
          footer: {
            html: {
              content: render_to_string(partial: 'shared/pdf_footer', formats: [:html])
            }
          }
        )

        invoice_filename = "invoice-#{@booking.invoice_number || @booking.booking_number}-#{Date.current.strftime('%Y%m%d')}.pdf"

        send_data pdf,
                  filename: invoice_filename,
                  type: 'application/pdf',
                  disposition: 'attachment'
      end
    end
  end

  def convert_to_order
    if @booking.order.present?
      redirect_to admin_order_path(@booking.order), notice: 'Order already exists for this booking.'
    elsif (order = @booking.convert_to_order!)
      redirect_to admin_order_path(order), notice: 'Order created successfully!'
    else
      redirect_to admin_booking_path(@booking), alert: 'Converting a booking into an order is currently unavailable.'
    end
  end

  # Status management actions
  def update_status
    new_status = params[:status]

    if @booking.next_possible_statuses.include?(new_status)
      case new_status
      when 'ordered_and_delivery_pending'
        @booking.update!(status: :ordered_and_delivery_pending)
        message = 'Booking moved to Ordered & Delivery Pending!'
      when 'confirmed'
        @booking.mark_as_confirmed!
        message = 'Booking confirmed successfully!'
      when 'processing'
        @booking.mark_as_processing!
        message = 'Order marked as processing!'
      when 'packed'
        @booking.mark_as_packed!
        message = 'Order packed successfully!'
      when 'shipped'
        @booking.mark_as_shipped!(params[:tracking_number])
        message = 'Order shipped successfully!'
      when 'out_for_delivery'
        @booking.mark_as_out_for_delivery!
        message = 'Order is out for delivery!'
      when 'delivered'
        @booking.mark_as_delivered!
        message = 'Order delivered and completed successfully!'
      when 'completed'
        @booking.mark_as_completed!
        message = 'Order completed!'
      else
        @booking.update!(status: new_status)
        message = "Status updated to #{new_status.humanize}!"
      end

      respond_to do |format|
        format.html {
          if params[:return_to] == 'index'
            redirect_to admin_bookings_path(list_state_params), notice: message
          else
            redirect_to admin_booking_path(@booking, list_state_params), notice: message
          end
        }
        format.json { render json: { success: true, message: message, new_status: @booking.status } }
      end
    else
      respond_to do |format|
        format.html { redirect_to admin_booking_path(@booking), alert: 'Invalid status transition!' }
        format.json { render json: { success: false, error: 'Invalid status transition!' } }
      end
    end
  end

  def cancel_order
    reason = params[:reason]
    @booking.cancel_order!(reason)
    redirect_to admin_booking_path(@booking, list_state_params), notice: 'Booking cancelled successfully!'
  end

  def mark_delivered
    @booking.mark_as_delivered!
    redirect_to admin_booking_path(@booking, list_state_params), notice: 'Order marked as delivered!'
  end

  def mark_completed
    @booking.mark_as_completed!
    redirect_to admin_booking_path(@booking, list_state_params), notice: 'Order marked as completed!'
  end

  def mark_fully_paid
    @booking.mark_as_fully_paid!
    redirect_to admin_booking_path(@booking, list_state_params), notice: 'Booking marked as fully paid!'
  end

  # Bulk "Mark as Paid" from the bookings list checkboxes — same per-booking
  # effect as mark_fully_paid.
  def bulk_mark_paid
    ids = Array(params[:booking_ids]).reject(&:blank?)
    scope = current_user.franchise? ? Booking.where(user_id: current_user.id) : Booking.all
    bookings = scope.where(id: ids).where("bookings.payment_status IS NULL OR bookings.payment_status NOT IN ('paid', 'refunded')")

    updated = 0
    failures = []
    bookings.find_each do |booking|
      booking.mark_as_fully_paid!
      updated += 1
    rescue => e
      failures << "##{booking.booking_number} (#{e.message})"
    end

    if updated.zero? && failures.empty?
      redirect_to admin_bookings_path(list_state_params), alert: 'No unpaid bookings were selected.'
    elsif failures.any?
      redirect_to admin_bookings_path(list_state_params),
                  alert: "Marked #{updated} booking(s) as paid. Failed: #{failures.join(', ')}"
    else
      redirect_to admin_bookings_path(list_state_params), notice: "Marked #{updated} booking(s) as paid."
    end
  end

  # JSON for the "Payment link" dialog on the bookings list / manage_stage:
  # a signed /pay/... link for the requested amount plus a ready WhatsApp URL.
  def payment_link
    if @booking.payment_status_paid?
      render json: { already_paid: true, message: "Booking ##{@booking.booking_number} is already paid." }
      return
    end
    unless PaymentLinkService.payable?(@booking)
      render json: { error: "A #{@booking.status} booking can't take a payment." }, status: :unprocessable_entity
      return
    end

    amount = params[:amount].present? ? params[:amount].to_d.round(2) : PaymentLinkService.default_amount(@booking)
    unless amount.positive? && amount <= 10_000_000
      render json: { error: "Enter an amount greater than 0." }, status: :unprocessable_entity
      return
    end

    url = payment_link_url(PaymentLinkService.token_for(@booking, amount))
    name = @booking.customer&.display_name.presence || @booking.customer_name.presence || "there"
    store = SystemSetting.business_settings&.business_name.presence || "our store"
    message = "Hi #{name}, please pay ₹#{format('%.2f', amount)} for your order ##{@booking.booking_number} from #{store} " \
              "using this secure link:\n#{url}\n\nThank you!"
    phone = (params[:phone].presence || @booking.customer&.mobile.presence || @booking.customer_phone).to_s.gsub(/\D/, "")
    phone = "91#{phone}" if phone.length == 10
    whatsapp = "https://wa.me/#{phone if phone.length >= 11}?text=#{ERB::Util.url_encode(message)}"

    render json: { url: url, message: message, whatsapp_url: whatsapp, amount: format("%.2f", amount) }
  end

  def approve_pre_booking
    unless @booking.pending_pre_booking_approval?
      redirect_to admin_bookings_path(list_state_params), alert: 'This booking is not a pending pre-booking.'
      return
    end

    @booking.approve_pre_booking!
    redirect_to admin_bookings_path(list_state_params), notice: "Pre-booking ##{@booking.booking_number} approved — customer notified."
  end

  def reject_pre_booking
    unless @booking.pending_pre_booking_approval?
      redirect_to admin_bookings_path(list_state_params), alert: 'This booking is not a pending pre-booking.'
      return
    end

    @booking.reject_pre_booking!(params[:reason])
    redirect_to admin_bookings_path(list_state_params), notice: "Pre-booking ##{@booking.booking_number} rejected."
  end

  def stage_transition
    @target_stage = params[:target_stage]

    unless @target_stage.present?
      redirect_to admin_booking_path(@booking), alert: 'Target stage not specified'
      return
    end

    unless @booking.next_possible_statuses.include?(@target_stage) ||
           (@booking.can_return? && @target_stage == 'returned')
      redirect_to admin_booking_path(@booking), alert: 'Invalid stage transition'
      return
    end

    # Load delivery people for shipped stage
    @delivery_people = DeliveryPerson.where(status: true).order(:first_name, :last_name) if @target_stage == 'shipped'
  end

  def process_stage_transition
    @target_stage = params[:target_stage]

    unless @target_stage.present?
      redirect_to admin_booking_path(@booking), alert: 'Target stage not specified'
      return
    end

    # Build stage transition data
    transition_data = build_transition_data

    # Update booking with stage-specific fields and transition history
    update_booking_with_transition(transition_data)

    case @target_stage
    when 'confirmed'
      process_confirmed_transition
    when 'processing'
      process_processing_transition
    when 'packed'
      process_packed_transition
    when 'shipped'
      process_shipped_transition
    when 'out_for_delivery'
      process_out_for_delivery_transition
    when 'delivered'
      process_delivered_transition
    when 'cancelled'
      process_cancelled_transition
    when 'returned'
      process_returned_transition
    else
      process_general_transition
    end
  end

  # Real-time data endpoint
  def realtime_data
    # Single GROUP BY replaces 9 separate COUNT queries
    counts = Booking.group(:status).count

    stats = {
      draft: counts['draft'] || 0,
      pending: counts['ordered_and_delivery_pending'] || 0,
      processing: (counts['confirmed'] || 0) + (counts['processing'] || 0) + (counts['packed'] || 0),
      shipped: (counts['shipped'] || 0) + (counts['out_for_delivery'] || 0),
      delivered: (counts['delivered'] || 0) + (counts['completed'] || 0),
      issues: (counts['cancelled'] || 0) + (counts['returned'] || 0),
      total: counts.values.sum,
      today_bookings: Booking.where(created_at: Date.current.all_day).count,
      total_revenue: Booking.where(status: %w[completed delivered]).sum(:total_amount),
      last_updated: Time.current.strftime('%I:%M:%S %p')
    }

    # Get recent bookings (last 5) — booking_items_count counter cache avoids
    # preloading every item row (or a per-row COUNT) just to display a number
    recent_bookings = Booking.recent.limit(5).includes(:customer).map do |booking|
      {
        id: booking.id,
        booking_number: booking.booking_number,
        customer_name: booking.customer&.display_name || booking.customer_name,
        status: booking.status,
        status_color: booking.status_color,
        status_icon: booking.status_icon,
        total_amount: booking.total_amount,
        created_at: booking.created_at.strftime('%d %b %Y %I:%M %p'),
        items_count: booking.booking_items_count
      }
    end

    render json: {
      success: true,
      stats: stats,
      recent_bookings: recent_bookings
    }
  rescue => e
    render json: {
      success: false,
      error: e.message
    }
  end

  # AJAX endpoints
  def search_products
    stock_sq = StockBatch.where(status: 'active')
                         .select("product_id, SUM(quantity_remaining) AS total_stock")
                         .group(:product_id)

    @products = Product.active
                       .select("products.*, COALESCE(sq.total_stock, 0) AS cached_stock")
                       .joins("LEFT JOIN (#{stock_sq.to_sql}) sq ON sq.product_id = products.id")
                       .includes(image_attachment: :blob)
                       .limit(10)
    # Every typed word must appear somewhere in the name (or SKU), in any
    # order — "ghee", "cow ghee" or "a2" all find "DESI COW GHEE (A2)".
    params[:q].to_s.split.each do |word|
      term = "%#{ActiveRecord::Base.sanitize_sql_like(word)}%"
      @products = @products.where("products.name ILIKE ? OR products.sku ILIKE ?", term, term)
    end

    render json: @products.map { |p|
      {
        id: p.id,
        text: "#{p.name} - #{p.formatted_selling_price}",
        name: p.name,
        price: p.selling_price,
        stock: p.total_batch_stock, # Use batch stock for accuracy
        stock_status: p.stock_status_enhanced,
        stock_status_text: p.stock_status_text_enhanced,
        out_of_stock: p.out_of_stock?,
        low_stock: p.low_stock?,
        minimum_threshold: p.minimum_stock_threshold,
        image_url: p.main_image_url
      }
    }
  end

  def search_customers
    @customers = Customer.where(
      "first_name ILIKE ? OR last_name ILIKE ? OR email ILIKE ? OR mobile ILIKE ?",
      "%#{params[:q]}%", "%#{params[:q]}%", "%#{params[:q]}%", "%#{params[:q]}%"
    ).limit(10)

    render json: @customers.map { |c|
      {
        id: c.id,
        text: "#{c.display_name} - #{c.mobile}",
        name: c.display_name,
        email: c.email,
        phone: c.mobile,
        address: c.address
      }
    }
  end

  # POST /admin/bookings/quick_create_customer
  #
  # Lets the booking form create a customer inline when a search turns up no
  # match, without leaving the booking in progress. Deliberately lighter than
  # Admin::CustomersController#create: no User login account, no password —
  # this just needs a bookable Customer record.
  def quick_create_customer
    customer = Customer.new(quick_customer_params)

    if customer.save
      render json: {
        success: true,
        customer: {
          id: customer.id,
          name: customer.display_name,
          mobile: customer.mobile,
          email: customer.email,
          address: customer.respond_to?(:address) ? customer.address : ''
        }
      }
    else
      render json: { success: false, errors: customer.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def manage_stage
    # This will render the manage_stage.html.erb view
    @delivery_people = DeliveryPerson.active.order(:first_name, :last_name).load_async
    @list_state = list_state_params
    @available_statuses = Booking.statuses.keys.map { |status| [status.humanize, status] }
    @next_stages = @booking.next_possible_statuses
  end

  # Polled by manage_stage's progress bar while FranchiseStockAutoReplenishJob
  # auto-requests/approves a franchise's stock shortfall and finishes
  # assigning the booking to them in the background.
  def franchise_replenish_progress
    progress = Rails.cache.read("franchise_stock_replenish_progress:#{params[:token]}")
    if progress.nil?
      # The entry is seeded synchronously before the job is enqueued (see
      # #update_stage) and kept for 30 min after it finishes, so a genuinely
      # missing entry means "gone/expired", not "succeeded". Report it as a
      # non-success terminal state — never as a silent success, which used
      # to let the page redirect as though the assignment had happened.
      render json: { done: true, success: false, missing: true, percent: 100,
                     error: 'Lost track of this assignment — it may not have completed. Reload the booking and check whether a franchise is assigned before retrying.' }
      return
    end

    render json: progress
  end

  def update_stage
    @list_state = list_state_params
    @target_stage = params[:target_stage] || params[:booking][:status]

    unless @target_stage.present?
      redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "Please select a target stage."
      return
    end

    begin
      # "paid" is a pseudo-stage only ever offered for pre-bookings (see
      # manage_stage.html.erb) — it tracks payment_status, not the booking's
      # actual status enum, so it's handled here instead of falling into the
      # generic status-transition logic below (which would otherwise try
      # `@booking.status = 'paid'`, an invalid enum value).
      if @target_stage == 'paid'
        unless @booking.is_pre_booking?
          redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "Marking paid from here is only available for pre-bookings."
          return
        end
        if @booking.payment_status_paid?
          redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "This booking is already marked as paid."
          return
        end

        @booking.mark_as_fully_paid!
        redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), notice: "Booking ##{@booking.booking_number} marked as fully paid."
        return
      end

      # A pending pre-booking's "2nd stage" (Admin Confirmed) is its approval
      # step — route it through approve_pre_booking! so it fires the same
      # confirmation email / side effects as the header "Approve Pre-Booking"
      # button and the index-page tick, instead of the generic status write
      # below which would silently skip them.
      if @target_stage == 'confirmed' && @booking.pending_pre_booking_approval?
        @booking.approve_pre_booking!
        redirect_to admin_bookings_path(@list_state), notice: "Pre-booking ##{@booking.booking_number} approved — customer notified."
        return
      end

      # Build transition data
      transition_data = build_stage_transition_data

      # Delivery assignment (to a franchise, or to an admin-picked delivery
      # person) is a one-time action on this page — once either has
      # happened, block any further attempt to reassign via this action
      # (header "Assign to Franchise" panel, the franchise radio in the
      # stage form, or resubmitting "Out for Delivery") rather than
      # silently overwriting who the booking was actually handed to.
      if @target_stage == 'out_for_delivery' && (@booking.delivery_franchise_id.present? || @booking.delivery_person_id.present?)
        assignee = @booking.delivery_franchise&.name || @booking.delivery_person&.full_name || 'someone'
        redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "This booking has already been assigned to #{assignee} for delivery."
        return
      end

      # A franchise fulfills a delivery from their own on-shelf stock (see
      # FranchiseInventory), not the central warehouse. If they're short on
      # any item the assignment still goes through — FranchiseInventory is
      # allowed to go negative (see FranchiseDeliveryAssignmentService), the
      # negative figure being the stock they now owe HQ. This runs inline in
      # the same transaction as the status save below (no background job).
      franchise = nil
      if transition_data[:delivery_mode] == 'franchise'
        franchise = Franchise.active.find_by(id: transition_data[:delivery_franchise_id])
        unless franchise
          redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "Please select a valid franchise."
          return
        end
      end

      # Update booking with new status and transition data. When assigning a
      # franchise, the booking's items are transferred from central stock to
      # the franchise's own ledger in the same transaction as the status
      # save, so a save failure can't leave stock moved with nothing to show
      # for it: central inventory is credited back (it was already deducted
      # at booking creation, but the warehouse never actually ships this
      # order now) and FranchiseInventory is debited by the same quantities.
      #
      # Under "Stock Allocation at Delivery" (SystemSetting.stock_allocation_at_delivery_enabled?),
      # nothing was ever deducted from central stock at booking creation, so
      # there's nothing to restore — just debit the franchise now, and mark
      # stock_allocated_at so Booking#allocate_inventory_at_delivery treats
      # this booking as already fulfilled.
      success = ActiveRecord::Base.transaction do
        if franchise
          FranchiseDeliveryAssignmentService.new(
            booking: @booking, franchise: franchise, actor: current_user, transition_data: transition_data
          ).call!
          true
        else
          update_booking_with_stage_transition(transition_data)
        end
      end

      if success
        success_notice = "Booking stage updated to #{@target_stage.humanize} successfully."
        if @target_stage == 'out_for_delivery' && transition_data[:delivery_mode] == 'franchise' && @booking.delivery_franchise.present?
          success_notice = "Franchise #{@booking.delivery_franchise.name} assigned and booking updated successfully."
        end
        redirect_to admin_bookings_path(@list_state), notice: success_notice
      else
        redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "Failed to update stage: #{@booking.errors.full_messages.join(', ')}"
      end
    rescue => e
      Rails.logger.error "Error in update_stage: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      redirect_to manage_stage_admin_booking_path(@booking, list_state: @list_state), alert: "Failed to update stage: #{e.message}"
    end
  end

  private

  # Prices follow the product cards in bookings/new so that a scanned item and
  # a clicked one cost the same.
  def scan_item(product, variant = nil)
    if variant
      price, b2b_price = variant.effective_price, variant.effective_b2b_price
      gst_rate, stock = variant.effective_gst_percentage, variant.available_stock
    else
      price, b2b_price = product.discount_price.presence || product.price, product.effective_b2b_price
      gst_rate, stock = (product.gst_enabled ? product.gst_percentage : 0), product.total_batch_stock
    end

    {
      product_id: product.id, variant_id: variant&.id,
      name: product.name, label: variant&.label,
      price: price.round, b2b_price: b2b_price.round,
      gst_rate: gst_rate.to_f, stock: stock.to_f
    }
  end

  # [period, from, to] for the list's date filter. Dates without a period (old
  # links) count as custom; either end may be left open.
  def date_filter
    today = Date.current
    case params[:period]
    when 'today' then return ['today', today, today]
    when 'this_week' then return ['this_week', today.beginning_of_week, today.end_of_week]
    when 'this_month' then return ['this_month', today.beginning_of_month, today.end_of_month]
    end

    from, to = %i[date_from date_to].map do |key|
      Date.iso8601(params[key].to_s)
    rescue Date::Error
      nil
    end
    from, to = to, from if from && to && from > to
    [('custom' if from || to), from, to]
  end

  def filters_applied?
    %i[search status period date_from date_to customer_id b2b booked_by affiliate_id category_id].any? do |key|
      params[key].present? && params[key].to_s.strip != ''
    end
  end

  # Read forward-carried list page/filter state from the nested `list_state`
  # param, never the top-level params (some actions, e.g. update_status,
  # use a top-level `status` param for their own purpose which would
  # otherwise collide with the list's `status` filter).
  def list_state_params
    params[:list_state]&.permit(*LIST_STATE_PARAMS)&.to_h || {}
  end

  def set_booking
    # manage_stage renders the customer, delivery person and delivery
    # franchise; one JOIN instead of a round trip for each.
    scope = case action_name
            when 'manage_stage' then Booking.eager_load(:customer, :delivery_person, :delivery_franchise)
            when 'show' then Booking.eager_load(:customer, :sales_receipt)
            else Booking
            end
    @booking = scope.find(params[:id])
  end

  # Everything the new-booking screen renders besides @booking — shared by
  # #new and every #create failure path that re-renders :new.
  def load_new_form_data
    # Fired first so they run on the async pool while the product query below
    # is in flight — each is a separate round trip to the remote DB.
    @customers = Customer.select(:id, :first_name, :middle_name, :last_name, :email, :mobile)
                        .order(:first_name, :last_name).load_async
    categories = Category.order(:display_order, :name).load_async
    variants = ProductVariant.where(product_id: Product.active.select(:id)).order(:id).load_async
    attachments = ActiveStorage::Attachment.eager_load(:blob)
                                           .where(record_type: 'Product', name: %w[image additional_images], record_id: Product.active.select(:id))
                                           .order(:id).load_async
    @stores = Store.active.order(:name).load_async

    # Stock shown here is every active batch for the product, regardless of
    # which store it sits in — the same number Product#total_batch_stock and
    # /admin/product-summary report, so the booking screen no longer disagrees
    # with the rest of the admin panel when a product's only stock happens to
    # be assigned to a store rather than the central (store_id IS NULL) pool.
    #
    # Categories, variants and images come from the parallel queries above, not
    # a JOIN: a JOIN repeats every product row (long description included) once
    # per variant. The two long columns this screen never shows are left out.
    stock_sql = "COALESCE((SELECT SUM(sb.quantity_remaining) FROM stock_batches sb " \
                "WHERE sb.product_id = products.id AND sb.status = 'active' AND sb.quantity_remaining > 0), 0)"
    @products = Product.active
                       .select(*(Product.column_names - %w[description price_history]).map(&:to_sym), Arel.sql("#{stock_sql} AS cached_stock"))
                       .order(Arel.sql("CASE WHEN #{stock_sql} > 0 THEN 0 ELSE 1 END ASC, products.name ASC, products.id ASC"))
                       .to_a
    Product.assign_loaded(@products, categories: categories.to_a, variants: variants.to_a, attachments: attachments.to_a)
    @categories = categories.select(&:status)

    @franchise_commission_enabled = SystemSetting.franchise_commission_enabled?
    # status and commission_percentage are included even though the view doesn't need them:
    # Franchise#set_defaults (after_initialize) reads both on every instantiation, and a
    # narrower select raises ActiveModel::MissingAttributeError.
    @franchises = @franchise_commission_enabled ? Franchise.active_for_booking_dropdown : Franchise.none
  end

  # Build transition data from form parameters
  def build_transition_data
    transition_data = {
      from_stage: @booking.status,
      to_stage: @target_stage,
      timestamp: Time.current,
      user_id: current_user.id,
      user_name: current_user.full_name || current_user.email
    }

    # Add stage-specific data based on target stage
    case @target_stage
    when 'shipped'
      transition_data[:courier_service] = params[:courier_service]
      transition_data[:tracking_number] = params[:tracking_number]
      transition_data[:shipping_charges] = params[:shipping_charges]
      transition_data[:expected_delivery_date] = params[:expected_delivery_date]
    when 'processing'
      transition_data[:processing_team] = params[:processing_team]
      transition_data[:expected_completion_time] = params[:expected_completion_time]
      transition_data[:estimated_processing_time] = params[:estimated_processing_time]
    when 'packed'
      transition_data[:package_weight] = params[:package_weight]
      transition_data[:package_dimensions] = params[:package_dimensions]
      transition_data[:quality_status] = params[:quality_status]
    when 'delivered'
      transition_data[:delivery_person] = params[:delivery_person]
      transition_data[:delivery_contact] = params[:delivery_contact]
      transition_data[:delivered_to] = params[:delivered_to]
      transition_data[:delivery_time] = params[:delivery_time]
      transition_data[:customer_satisfaction] = params[:customer_satisfaction]
    when 'cancelled'
      transition_data[:cancellation_reason] = params[:cancellation_reason]
    when 'returned'
      transition_data[:return_reason] = params[:return_reason]
      transition_data[:return_condition] = params[:return_condition]
      transition_data[:refund_amount] = params[:refund_amount]
      transition_data[:refund_method] = params[:refund_method]
    end

    # Add transition notes
    transition_data[:transition_notes] = params[:transition_notes] if params[:transition_notes].present?

    transition_data
  end

  # Update booking with stage transition data
  def update_booking_with_transition(transition_data)
    # Get current stage history or initialize empty array
    current_history = @booking.stage_history.present? ? JSON.parse(@booking.stage_history) : []

    # Add new transition to history
    current_history << transition_data

    # Prepare update attributes
    update_attrs = {
      status: @target_stage,
      stage_history: current_history.to_json,
      stage_updated_at: Time.current,
      stage_updated_by: current_user.id,
      transition_notes: transition_data[:transition_notes]
    }

    # Add stage-specific fields to booking
    case @target_stage
    when 'shipped'
      update_attrs[:courier_service] = params[:courier_service] if params[:courier_service].present?
      update_attrs[:tracking_number] = params[:tracking_number] if params[:tracking_number].present?
      update_attrs[:shipping_charges] = params[:shipping_charges] if params[:shipping_charges].present?
      update_attrs[:expected_delivery_date] = params[:expected_delivery_date] if params[:expected_delivery_date].present?
    when 'processing'
      update_attrs[:processing_team] = params[:processing_team] if params[:processing_team].present?
      update_attrs[:expected_completion_time] = params[:expected_completion_time] if params[:expected_completion_time].present?
      update_attrs[:estimated_processing_time] = params[:estimated_processing_time] if params[:estimated_processing_time].present?
    when 'packed'
      update_attrs[:package_weight] = params[:package_weight] if params[:package_weight].present?
      update_attrs[:package_dimensions] = params[:package_dimensions] if params[:package_dimensions].present?
      update_attrs[:quality_status] = params[:quality_status] if params[:quality_status].present?
    when 'delivered'
      update_attrs[:delivery_person] = params[:delivery_person] if params[:delivery_person].present?
      update_attrs[:delivery_contact] = params[:delivery_contact] if params[:delivery_contact].present?
      update_attrs[:delivered_to] = params[:delivered_to] if params[:delivered_to].present?
      update_attrs[:delivery_time] = params[:delivery_time] if params[:delivery_time].present?
      update_attrs[:customer_satisfaction] = params[:customer_satisfaction] if params[:customer_satisfaction].present?
    when 'cancelled'
      update_attrs[:cancellation_reason] = params[:cancellation_reason] if params[:cancellation_reason].present?
    when 'returned'
      update_attrs[:return_reason] = params[:return_reason] if params[:return_reason].present?
      update_attrs[:return_condition] = params[:return_condition] if params[:return_condition].present?
      update_attrs[:refund_amount] = params[:refund_amount] if params[:refund_amount].present?
      update_attrs[:refund_method] = params[:refund_method] if params[:refund_method].present?
    end

    @booking.update!(update_attrs)
  rescue => e
    Rails.logger.error "Error updating booking with transition data: #{e.message}"
    raise e
  end

  def build_stage_transition_data
    transition_data = {
      from_stage: @booking.status,
      to_stage: @target_stage,
      timestamp: Time.current,
      user_id: current_user.id,
      user_name: current_user.try(:full_name) || current_user.email
    }

    # Add stage-specific data
    case @target_stage
    when 'shipped'
      transition_data[:courier_service] = params[:courier_service]
      transition_data[:tracking_number] = params[:tracking_number]
      transition_data[:shipping_charges] = params[:shipping_charges]
      transition_data[:expected_delivery_date] = params[:expected_delivery_date]
    when 'out_for_delivery'
      transition_data[:delivery_mode] = franchise_delivery_mode_requested? ? 'franchise' : 'delivery_person'
      if transition_data[:delivery_mode] == 'franchise'
        transition_data[:delivery_franchise_id] = params[:delivery_franchise_id]
      else
        transition_data[:delivery_person_id] = params[:delivery_person_id]
        transition_data[:delivery_person] = params[:delivery_person]
        transition_data[:delivery_contact] = params[:delivery_contact]
      end
    when 'delivered'
      transition_data[:delivery_person] = params[:delivery_person]
      transition_data[:delivery_time] = params[:delivery_time]
      transition_data[:customer_satisfaction] = params[:customer_satisfaction]
    when 'cancelled'
      transition_data[:cancellation_reason] = params[:cancellation_reason]
      transition_data[:refund_amount] = params[:refund_amount]
    when 'returned'
      transition_data[:return_reason] = params[:return_reason]
      transition_data[:refund_amount] = params[:refund_amount]
    end

    transition_data[:notes] = params[:transition_notes] if params[:transition_notes].present?
    transition_data
  end

  def update_booking_with_stage_transition(transition_data)
    @booking.status = @target_stage

    # Store transition-specific fields
    case @target_stage
    when 'shipped'
      @booking.tracking_number = transition_data[:tracking_number] if transition_data[:tracking_number].present?
      @booking.shipping_charges = transition_data[:shipping_charges] if transition_data[:shipping_charges].present?
      @booking.expected_delivery_date = transition_data[:expected_delivery_date] if transition_data[:expected_delivery_date].present?
      @booking.courier_service = transition_data[:courier_service] if transition_data[:courier_service].present?
    when 'delivered'
      @booking.delivery_time = transition_data[:delivery_time] if transition_data[:delivery_time].present?
      @booking.customer_satisfaction = transition_data[:customer_satisfaction] if transition_data[:customer_satisfaction].present?
      # `delivery_person` is both a belongs_to association (delivery_person_id)
      # and a free-text string column on this table; the association method
      # shadows the column reader/writer, so `@booking.delivery_person = "name"`
      # raises ActiveRecord::AssociationTypeMismatch. write_attribute bypasses
      # the association method and writes the string column directly.
      @booking.write_attribute(:delivery_person, transition_data[:delivery_person]) if transition_data[:delivery_person].present?
      @booking.delivered_to = transition_data[:delivered_to] if transition_data[:delivered_to].present?
    when 'cancelled'
      @booking.cancellation_reason = transition_data[:cancellation_reason] if transition_data[:cancellation_reason].present?
      @booking.refund_amount = transition_data[:refund_amount] if transition_data[:refund_amount].present?
    when 'returned'
      @booking.return_reason = transition_data[:return_reason] if transition_data[:return_reason].present?
      @booking.refund_amount = transition_data[:refund_amount] if transition_data[:refund_amount].present?
      @booking.return_condition = transition_data[:return_condition] if transition_data[:return_condition].present?
    when 'processing'
      @booking.processing_team = transition_data[:processing_team] if transition_data[:processing_team].present?
      @booking.estimated_processing_time = transition_data[:estimated_processing_time] if transition_data[:estimated_processing_time].present?
    when 'packed'
      @booking.package_weight = transition_data[:package_weight] if transition_data[:package_weight].present?
      @booking.package_dimensions = transition_data[:package_dimensions] if transition_data[:package_dimensions].present?
      @booking.quality_status = transition_data[:quality_status] if transition_data[:quality_status].present?
    when 'out_for_delivery'
      @booking.delivery_mode = transition_data[:delivery_mode] if transition_data[:delivery_mode].present?
      if transition_data[:delivery_mode] == 'franchise'
        @booking.delivery_franchise_id = transition_data[:delivery_franchise_id] if transition_data[:delivery_franchise_id].present?
      else
        # See the write_attribute note above — same association/column name
        # collision applies here.
        @booking.write_attribute(:delivery_person, transition_data[:delivery_person]) if transition_data[:delivery_person].present?
        @booking.delivery_contact = transition_data[:delivery_contact] if transition_data[:delivery_contact].present?
        @booking.delivery_person_id = transition_data[:delivery_person_id] if transition_data[:delivery_person_id].present?
      end
    end

    # Update stage history - parse existing JSON and add new entry
    begin
      history = @booking.stage_history.present? ? JSON.parse(@booking.stage_history) : []
    rescue JSON::ParserError
      history = []
    end

    history << transition_data.stringify_keys
    @booking.stage_history = history.to_json
    @booking.stage_updated_at = Time.current
    @booking.stage_updated_by = current_user.id

    # Add notes if provided
    if transition_data[:notes].present?
      @booking.transition_notes = [@booking.transition_notes, transition_data[:notes]].compact.join("\n---\n")
    end

    @booking.save!
  rescue => e
    Rails.logger.error "Failed to update booking stage: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")
    raise e
  end

  def booking_params
    permitted = params.require(:booking).permit(
      :customer_id, :customer_name, :customer_email, :customer_phone,
      :payment_method, :payment_status, :discount_amount, :notes,
      :delivery_address, :cash_received, :change_amount, :status, :store_id,
      :booking_date, :is_b2b, :franchise_id, :franchise_discount_type, :franchise_discount_value,
      :coupon_code, :customer_gstin,
      booking_items_attributes: [:id, :product_id, :product_variant_id, :quantity, :price, :_destroy]
    )
    # customer_gstin's migration may not have run yet on this DB.
    permitted.delete(:customer_gstin) unless Booking.column_names.include?('customer_gstin')
    # GSTIN only belongs on B2B bookings.
    permitted[:customer_gstin] = nil if permitted.key?(:customer_gstin) && permitted.key?(:is_b2b) && !ActiveModel::Type::Boolean.new.cast(permitted[:is_b2b])
    permitted
  end

  def quick_customer_params
    params.require(:customer).permit(:first_name, :last_name, :email, :mobile, :notes)
  end

  # Admin bookings are never blocked by stock (see #create — skip_stock_check).
  # An out-of-stock product still books; BookingItem#reduce_product_stock pushes
  # the batch and products.stock negative for the shortfall. Kept as a method
  # (rather than deleting the two call sites) so the create/update flow reads
  # the same as before — it just always says "yes".
  def validate_stock_availability(_booking, is_update: false)
    true
  end

  # Stage transition processing methods
  def process_confirmed_transition
    # The booking status and data have already been updated in update_booking_with_transition
    # Just need to provide the redirect response

    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking confirmed successfully!' }
      format.json { render json: { success: true, message: 'Booking confirmed successfully!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error confirming booking: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_processing_transition
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking moved to processing!' }
      format.json { render json: { success: true, message: 'Booking moved to processing!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error processing booking: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_packed_transition
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking marked as packed!' }
      format.json { render json: { success: true, message: 'Booking marked as packed!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error packing booking: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_shipped_transition
    # Validation for required fields
    unless params[:courier_service].present? && params[:tracking_number].present?
      respond_to do |format|
        format.html { redirect_to admin_bookings_path, alert: 'Courier service and tracking number are required for shipping' }
        format.json { render json: { success: false, error: 'Courier service and tracking number are required for shipping' } }
      end
      return
    end

    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking marked as shipped with tracking details!' }
      format.json { render json: { success: true, message: 'Booking marked as shipped with tracking details!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error shipping booking: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  # Single source of truth for whether this request is asking for the
  # franchise-delivery path — always re-checks the feature flag so a crafted
  # request can't set delivery_franchise_id while the feature is disabled.
  def franchise_delivery_mode_requested?
    params[:delivery_mode] == 'franchise' && SystemSetting.franchise_commission_enabled? &&
      SystemSetting.franchise_delivery_assignment_enabled?
  end

  # A franchise assigned to deliver @booking fulfills it from their own
  # FranchiseInventory stock, not the central warehouse — this is the gate
  # that decides whether they're allowed to be assigned at all. Returns a
  # list of human-readable shortfall strings (one per booking_item they
  # don't have enough of), empty if they can cover every item.
  def franchise_stock_shortfall(franchise)
    @booking.booking_items.includes(:product).filter_map do |item|
      next if item.product_id.blank? || item.quantity.to_f <= 0

      available = FranchiseInventory.balance_for(franchise, item.product)
      next if available >= item.quantity.to_f

      "#{item.product&.name || 'item'} (needs #{item.quantity}, has #{available})"
    end
  end

  # The franchise-transfer stock movements (consuming FranchiseInventory,
  # restoring central stock) live in FranchiseDeliveryAssignmentService now,
  # shared with FranchiseStockAutoReplenishJob's post-replenishment path.

  def process_out_for_delivery_transition
    if franchise_delivery_mode_requested?
      unless params[:delivery_franchise_id].present?
        respond_to do |format|
          format.html { redirect_to manage_stage_admin_booking_path(@booking), alert: 'Please select a franchise for out for delivery' }
          format.json { render json: { success: false, error: 'Please select a franchise for out for delivery' } }
        end
        return
      end
    else
      # Validation for required fields
      unless params[:delivery_person_id].present?
        respond_to do |format|
          format.html { redirect_to manage_stage_admin_booking_path(@booking), alert: 'Please select a delivery person for out for delivery' }
          format.json { render json: { success: false, error: 'Please select a delivery person for out for delivery' } }
        end
        return
      end
    end

    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking marked as out for delivery with delivery person assigned!' }
      format.json { render json: { success: true, message: 'Booking marked as out for delivery with delivery person assigned!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error updating delivery status: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_delivered_transition
    # Auto-transition to completed as per original logic
    @booking.update!(status: :completed)

    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking marked as delivered and completed!' }
      format.json { render json: { success: true, message: 'Booking marked as delivered and completed!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error marking as delivered: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_cancelled_transition
    unless params[:cancellation_reason].present?
      respond_to do |format|
        format.html { redirect_to admin_bookings_path, alert: 'Cancellation reason is required' }
        format.json { render json: { success: false, error: 'Cancellation reason is required' } }
      end
      return
    end

    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Booking cancelled successfully!' }
      format.json { render json: { success: true, message: 'Booking cancelled successfully!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error cancelling booking: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_returned_transition
    unless params[:return_reason].present?
      respond_to do |format|
        format.html { redirect_to admin_bookings_path, alert: 'Return reason is required' }
        format.json { render json: { success: false, error: 'Return reason is required' } }
      end
      return
    end

    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: 'Return processed successfully!' }
      format.json { render json: { success: true, message: 'Return processed successfully!', status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error processing return: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def process_general_transition
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, notice: "Booking updated to #{@target_stage.humanize}!" }
      format.json { render json: { success: true, message: "Booking updated to #{@target_stage.humanize}!", status: @booking.status } }
    end
  rescue => e
    respond_to do |format|
      format.html { redirect_to admin_bookings_path, alert: "Error updating booking: #{e.message}" }
      format.json { render json: { success: false, error: e.message } }
    end
  end

  def generate_immediate_invoice_for_booking(booking)
    booking.generate_quick_invoice!
  end
end