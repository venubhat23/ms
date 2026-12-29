class Api::V1::Mobile::EcommerceController < Api::V1::Mobile::BaseController
  before_action :authenticate_customer!, except: [:products, :banners, :featured_products]
  before_action :set_category, only: [:category_details, :category_products]
  before_action :set_product, only: [:product_details, :check_delivery]

  # GET /api/v1/mobile/ecommerce/categories
  def categories
    categories_data = Rails.cache.fetch(MobileApiCache.categories_key, expires_in: MobileApiCache::CATEGORY_TTL) do
      # Product counts in one grouped query and images preloaded, instead of
      # loading every product row and an attachment + blob query per category.
      product_counts = Product.group(:category_id).count
      Category.active.ordered.includes(image_attachment: :blob).map do |category|
        {
          id: category.id,
          name: category.name,
          description: category.description,
          image_url: category.image.attached? ? url_for(category.image) : nil,
          products_count: product_counts[category.id] || 0,
          display_order: category.display_order
        }
      end
    end

    render json: {
      success: true,
      data: categories_data,
      message: 'Categories retrieved successfully'
    }
  end

  # GET /api/v1/mobile/ecommerce/categories/:id
  def category_details
    category_data = {
      id: @category.id,
      name: @category.name,
      description: @category.description,
      image_url: @category.image.attached? ? url_for(@category.image) : nil,
      products_count: @category.products_count,
      display_order: @category.display_order
    }

    json_response({
      success: true,
      data: category_data,
      message: 'Category details retrieved successfully'
    })
  end

  # GET /api/v1/mobile/ecommerce/products
  def products
    page = params[:page]&.to_i || 1
    per_page = params[:per_page]&.to_i || 20
    per_page = [per_page, 50].min

    cache_params = {
      page: page, per_page: per_page,
      category_id: params[:category_id], min_price: params[:min_price],
      max_price: params[:max_price], search: params[:search], sort_by: params[:sort_by]
    }
    cache_key = MobileApiCache.products_key(cache_params)

    result = Rails.cache.fetch(cache_key, expires_in: MobileApiCache::PRODUCT_TTL) do
      scope = Product.active.available_for_sale

      scope = scope.where(category_id: params[:category_id]) if params[:category_id].present?
      scope = scope.where('price >= ?', params[:min_price]) if params[:min_price].present?
      scope = scope.where('price <= ?', params[:max_price]) if params[:max_price].present?
      scope = scope.search(params[:search]) if params[:search].present?

      case params[:sort_by]
      when 'price_low'  then scope = scope.order(:price)
      when 'price_high' then scope = scope.order(price: :desc)
      when 'name'       then scope = scope.order(:name)
      when 'newest'     then scope = scope.recent
      when 'rating'
        scope = scope.joins(:product_reviews).group('products.id')
                     .order('AVG(product_reviews.rating) DESC NULLS LAST')
      else
        scope = scope.by_stock_availability
      end

      count_result = scope.async_count # overlaps with the page-id query below
      # Page ids only, from the (possibly grouped/sorted) filter scope above —
      # the actual product rows (with stock/review/image preloads) are fetched
      # separately below so the cached_stock LEFT JOIN/select never has to
      # coexist with a GROUP BY in the same query (Rails' .count breaks when
      # a custom .select and .group are combined on the same relation).
      page_ids = scope.offset((page - 1) * per_page).limit(per_page).pluck(:id)
      count_result = count_result.value
      total_count = count_result.is_a?(Hash) ? count_result.size : count_result

      { products_data: fetch_products_for_listing(page_ids).map { |p| format_product_data(p) }, total_count: total_count }
    end

    json_response({
      success: true,
      data: {
        products: result[:products_data],
        pagination: {
          current_page: page,
          per_page: per_page,
          total_count: result[:total_count],
          total_pages: (result[:total_count].to_f / per_page).ceil,
          has_next_page: page < (result[:total_count].to_f / per_page).ceil,
          has_prev_page: page > 1
        },
        applied_filters: {
          category_id: params[:category_id],
          min_price: params[:min_price],
          max_price: params[:max_price],
          search: params[:search],
          sort_by: params[:sort_by]
        }
      },
      message: 'Products retrieved successfully'
    })
  end

  # GET /api/v1/mobile/ecommerce/categories/:id/products
  def category_products
    page = params[:page]&.to_i || 1
    per_page = params[:per_page]&.to_i || 20
    per_page = [per_page, 50].min

    @products = Product.active.available_for_sale.where(category_id: @category.id)

    @products = @products.where('price >= ?', params[:min_price]) if params[:min_price].present?
    @products = @products.where('price <= ?', params[:max_price]) if params[:max_price].present?
    @products = @products.search(params[:search]) if params[:search].present?

    case params[:sort_by]
    when 'price_low' then @products = @products.order(:price)
    when 'price_high' then @products = @products.order(price: :desc)
    when 'name' then @products = @products.order(:name)
    when 'newest' then @products = @products.recent
    when 'rating'
      @products = @products.joins(:product_reviews)
                           .group('products.id')
                           .order('AVG(product_reviews.rating) DESC NULLS LAST')
    else
      @products = @products.order(:name)
    end

    count_result = @products.async_count # overlaps with the page-id query below

    page_ids = @products.offset((page - 1) * per_page).limit(per_page).pluck(:id)
    count_result = count_result.value
    total_count = count_result.is_a?(Hash) ? count_result.size : count_result

    products_data = fetch_products_for_listing(page_ids).map { |product| format_product_data(product) }

    json_response({
      success: true,
      data: {
        products: products_data,
        pagination: {
          current_page: page,
          per_page: per_page,
          total_count: total_count,
          total_pages: (total_count.to_f / per_page).ceil,
          has_next_page: page < (total_count.to_f / per_page).ceil,
          has_prev_page: page > 1
        },
        category: {
          id: @category.id,
          name: @category.name
        },
        applied_filters: {
          min_price: params[:min_price],
          max_price: params[:max_price],
          search: params[:search],
          sort_by: params[:sort_by]
        }
      },
      message: 'Category products retrieved successfully'
    })
  end

  # POST /api/v1/mobile/ecommerce/bookings
  def create_booking
    booking_params = params.require(:booking).permit(
      :customer_id, :customer_name, :customer_email, :customer_phone, :delivery_address,
      :payment_method, :notes, :pincode, :latitude, :longitude, :use_wallet, :wallet_amount,
      :is_pre_booking,
      booking_items_attributes: [:product_id, :product_variant_id, :quantity, :price]
    )

    # Validate required fields
    required_fields = [:customer_id, :delivery_address, :pincode]
    missing_fields = required_fields.select { |field| booking_params[field].blank? }

    if missing_fields.any?
      return render json: {
        success: false,
        message: 'Required fields are missing',
        missing_fields: missing_fields,
        required_fields: {
          customer_id: 'Customer ID is required',
          delivery_address: 'Delivery address is required',
          pincode: 'Pincode is required'
        }
      }, status: :unprocessable_entity
    end

    # Find customer from customer_id parameter
    customer = Customer.find_by(id: booking_params[:customer_id])

    unless customer
      return render json: {
        success: false,
        message: 'Customer not found',
        error: 'Please provide a valid customer_id'
      }, status: :not_found
    end

    # Extract location data for validation
    pincode = booking_params[:pincode]
    latitude = booking_params[:latitude]
    longitude = booking_params[:longitude]

    # Validate pincode if provided
    # if pincode.present?
    #   pincode_validation = validate_pincode(pincode)
    #   unless pincode_validation[:valid]
    #     return json_response({
    #       success: false,
    #       message: 'Invalid pincode provided',
    #       error_details: pincode_validation
    #     }, :unprocessable_entity)
    #   end
    # end

    # Validate products availability and delivery
    unavailable_products = []
    available_products = []

    # Batch-load every product referenced in the cart in one query (was a
    # Product.active.find per item) — reused again after save, below.
    requested_product_ids = booking_params[:booking_items_attributes]&.map { |i| i[:product_id] }&.uniq || []
    products_by_id = Product.active.where(id: requested_product_ids).index_by(&:id)
    requested_variant_ids = booking_params[:booking_items_attributes]&.filter_map { |i| i[:product_variant_id].presence }&.uniq || []
    variants_by_id = ProductVariant.where(id: requested_variant_ids).index_by(&:id)

    booking_params[:booking_items_attributes]&.each do |item_params|
      product_id = item_params[:product_id]
      variant_id = item_params[:product_variant_id]
      quantity = item_params[:quantity].to_f

      begin
        product = products_by_id[product_id.to_i]
        raise ActiveRecord::RecordNotFound unless product

        # Stock is looked up for display/response purposes only — the mobile
        # app is allowed to book past available stock (unlike the admin
        # panel), so a shortage here no longer blocks the booking.
        if product.has_multiple_quantities? && variant_id.present?
          variant = variants_by_id[variant_id.to_i]
          avail = variant ? variant.available_stock.to_f : 0.0
        else
          avail = product.available_quantity
        end

        # Product is available
        available_products << {
          product_id: product.id,
          product_name: product.name,
          requested_quantity: quantity,
          available_stock: avail,
          price: product.selling_price,
          delivery_charge: pincode.present? ? product.delivery_info_for(pincode)[:delivery_charge] : 0
        }

      rescue ActiveRecord::RecordNotFound
        unavailable_products << {
          product_id: product_id,
          product_name: 'Unknown',
          requested_quantity: quantity,
          available_stock: 0,
          reason: 'Product not found'
        }
      end
    end

    # If any products are unavailable, return error with details
    if unavailable_products.any?
      return render json: {
        success: false,
        message: 'Some products are not available for booking',
        data: {
          unavailable_products: unavailable_products,
          available_products: available_products,
          # pincode_info: pincode.present? ? pincode_validation : nil,
          pincode_info: nil,
          location_info: {
            pincode: pincode,
            latitude: latitude,
            longitude: longitude
          }
        }
      }, status: :unprocessable_entity
    end

    # All products are available, proceed with booking creation in transaction
    begin
      Rails.logger.info "Creating booking with params: #{booking_params.except(:booking_items_attributes)}"
      Rails.logger.info "Booking items: #{booking_params[:booking_items_attributes]}"
      Rails.logger.info "Customer: #{customer&.display_name} (ID: #{customer&.id})"
      Rails.logger.info "Current user: #{@current_user&.id}"

      wallet_deduction_txn = nil
      wallet_requested = ActiveModel::Type::Boolean.new.cast(booking_params[:use_wallet])
      wallet_note = nil

      # Pre-booking: a reservation that waits for admin approval
      # (Booking#pending_pre_booking_approval?). Only honoured while the admin
      # has the feature switched on (SystemSetting.allow_pre_booking_enabled?,
      # surfaced to the app as `is_pre_booking_enabled` at login) — otherwise
      # the flag is ignored and a normal booking is created. Wallet payment
      # (use_wallet / wallet_amount) is still allowed on a pre-booking.
      pre_booking_requested = ActiveModel::Type::Boolean.new.cast(booking_params[:is_pre_booking]) &&
                              SystemSetting.allow_pre_booking_enabled?

      ActiveRecord::Base.transaction do
        @booking = Booking.new(booking_params.except(:pincode, :latitude, :longitude, :use_wallet, :wallet_amount, :is_pre_booking))
        @booking.is_pre_booking = pre_booking_requested

        # Ensure customer association is properly set
        @booking.customer_id = customer.id
        @booking.customer = customer
        @booking.user = nil # Mobile bookings don't have associated admin users
        @booking.booking_date = Time.current
        @booking.status = 'ordered_and_delivery_pending'
        @booking.booked_by = 'mobile_api'
        @booking.skip_stock_check = true

        Rails.logger.info "Booking created with customer_id: #{@booking.customer_id}"
        Rails.logger.info "Booking valid? #{@booking.valid?}"
        unless @booking.valid?
          Rails.logger.error "Booking validation errors: #{@booking.errors.full_messages}"
        end

        # Save location data to customer if provided
        if customer && (latitude.present? || longitude.present? || pincode.present?)
          customer_updates = {}
          customer_updates[:latitude] = latitude if latitude.present?
          customer_updates[:longitude] = longitude if longitude.present?
          customer_updates[:location_obtained_at] = Time.current
          customer.update!(customer_updates)
        end

        # Customer Wallet: optionally pay for the booking (fully or
        # partially) from the customer's wallet balance. #{@booking.valid?}
        # above already ran calculate_totals via before_validation, so
        # total_amount and booking_number are available here before save.
        if wallet_requested
          if SystemSetting.customer_wallet_enabled?
            wallet = CustomerWallet.for_customer(customer)
            wallet_balance = wallet.balance.to_f
            booking_total  = @booking.total_amount.to_f

            # When the caller passes an explicit wallet_amount, apply exactly
            # that amount (validated against the wallet balance and the
            # booking total); otherwise apply the maximum possible (the whole
            # balance, capped at the booking total).
            if booking_params[:wallet_amount].present?
              deduction = booking_params[:wallet_amount].to_f.round(2)

              if deduction <= 0
                render json: {
                  success: false,
                  message: 'wallet_amount must be greater than 0'
                }, status: :unprocessable_entity
                raise ActiveRecord::Rollback
              elsif deduction > wallet_balance
                render json: {
                  success: false,
                  message: "Insufficient wallet balance. Available #{wallet.formatted_balance}, requested ₹#{deduction}"
                }, status: :unprocessable_entity
                raise ActiveRecord::Rollback
              elsif deduction > booking_total
                render json: {
                  success: false,
                  message: "wallet_amount (₹#{deduction}) cannot exceed the booking total (₹#{booking_total.round(2)})"
                }, status: :unprocessable_entity
                raise ActiveRecord::Rollback
              end
            else
              deduction = [wallet_balance, booking_total].min.round(2)
            end

            if deduction > 0
              wallet_deduction_txn = wallet.deduct_money(
                deduction,
                "Payment for Booking ##{@booking.booking_number}"
              )
              @booking.wallet_amount_used = deduction

              remaining = (@booking.total_amount.to_f - deduction).round(2)
              if remaining <= 0
                @booking.payment_status = 'paid'
                @booking.payment_method = 'wallet'
              else
                @booking.payment_status = 'partially_paid'
              end
            else
              wallet_note = 'Wallet balance is 0 — booking was not paid from wallet.'
            end
          else
            wallet_note = 'Customer wallet feature is currently disabled.'
          end
        end

        @booking.save!

        # Now that the booking has an id, link the wallet transaction to it
        # so both records point at each other end-to-end.
        if wallet_deduction_txn
          wallet_deduction_txn.update!(booking_id: @booking.id)
          @booking.update_column(:wallet_transaction_id, wallet_deduction_txn.id)
        end

        # Variant stock is now decremented by BookingItem's own stock
        # callbacks (BookingItem#adjust_variant_stock!), same as every other
        # channel — no manual decrement here, or it would count twice.

        booking_response_data = format_booking_data(@booking).merge({
          location_saved: {
            latitude: latitude,
            longitude: longitude,
            pincode: pincode
          },
          available_products: available_products,
          stock_updated: true,
          wallet_note: wallet_note,
          wallet_balance: CustomerWallet.for_customer(customer).balance.to_f
        })

        render json: {
          success: true,
          data: booking_response_data,
          message: 'Booking created successfully with product availability verified'
        }, status: :created
      end

    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.error "Booking validation failed: #{e.record.errors.full_messages}"
      Rails.logger.error "Booking attributes: #{e.record.attributes}"
      render json: {
        success: false,
        message: 'Booking creation failed',
        errors: e.record.errors.full_messages,
        booking_attributes: e.record.attributes,
        available_products: available_products
      }, status: :unprocessable_entity
    rescue => e
      render json: {
        success: false,
        message: 'Booking creation failed due to system error',
        error: e.message,
        available_products: available_products
      }, status: :internal_server_error
    end
  end

  # GET /api/v1/mobile/ecommerce/bookings
  def bookings
    page = params[:page]&.to_i || 1
    per_page = params[:per_page]&.to_i || 20
    per_page = [per_page, 50].min

    # Mobile API is only for customers. authenticate_customer! already
    # resolved a customer token to a Customer — reuse it instead of
    # re-querying; other token roles keep the email match.
    customer = request_customer
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    @bookings = customer.bookings.recent.includes(:franchise, booking_items: [:product_variant, { product: :product_variants }])
    user_type = 'customer'

    # Filter by status if provided
    @bookings = @bookings.where(status: params[:status]) if params[:status].present?

    total_count = @bookings.async_count # overlaps with the page query below
    @bookings = @bookings.offset((page - 1) * per_page).limit(per_page)

    bookings_data = @bookings.map { |booking| format_booking_data(booking) }
    total_count = total_count.value

    json_response({
      success: true,
      data: {
        bookings: bookings_data,
        user_type: user_type,
        pagination: {
          current_page: page,
          per_page: per_page,
          total_count: total_count,
          total_pages: (total_count.to_f / per_page).ceil,
          has_next_page: page < (total_count.to_f / per_page).ceil,
          has_prev_page: page > 1
        }
      },
      message: 'Bookings retrieved successfully'
    })
  end

  # GET /api/v1/mobile/ecommerce/orders
  def orders
    customer = request_customer
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    page = params[:page]&.to_i || 1
    per_page = params[:per_page]&.to_i || 20
    per_page = [per_page, 50].min

    @orders = customer.orders.recent.includes(order_items: [:product_variant, { product: [:product_variants, *ORDER_ITEM_PRODUCT_PRELOADS] }])

    # Filter by status if provided
    @orders = @orders.where(status: params[:status]) if params[:status].present?

    total_count = @orders.async_count # overlaps with the page query below
    @orders = @orders.offset((page - 1) * per_page).limit(per_page)

    orders_data = @orders.map { |order| format_order_data(order) }
    total_count = total_count.value

    json_response({
      success: true,
      data: {
        orders: orders_data,
        pagination: {
          current_page: page,
          per_page: per_page,
          total_count: total_count,
          total_pages: (total_count.to_f / per_page).ceil,
          has_next_page: page < (total_count.to_f / per_page).ceil,
          has_prev_page: page > 1
        }
      },
      message: 'Orders retrieved successfully'
    })
  end

  # GET /api/v1/mobile/ecommerce/orders/:id
  def order_details
    customer = request_customer
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    @order = customer.orders.includes(order_items: [:product_variant, { product: [:product_variants, *ORDER_ITEM_PRODUCT_PRELOADS] }]).find(params[:id])

    json_response({
      success: true,
      data: format_order_data(@order, include_items: true),
      message: 'Order details retrieved successfully'
    })
  rescue ActiveRecord::RecordNotFound
    json_response({ success: false, message: 'Order not found' }, :not_found)
  end

  # GET /api/v1/mobile/ecommerce/profile
  def customer_profile
    customer = request_customer
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    # Get statistics — collapsed from 3 round trips (orders count, bookings
    # count, orders sum) into 2, one per table, matching the same fix in
    # authentication_controller.rb#get_customer_portfolio_stats.
    # All four are independent, so they're fired together (async) and their
    # round trips overlap instead of running back to back.
    order_stats = customer.orders.async_pick(Arel.sql(<<~SQL.squish))
      COUNT(*),
      COALESCE(SUM(total_amount) FILTER (WHERE status NOT IN ('cancelled', 'returned')), 0)
    SQL
    bookings_count = customer.bookings.async_count

    # Get recent activity
    recent_orders = customer.orders.recent.limit(5).load_async
    recent_bookings = customer.bookings.recent.includes(:franchise).limit(5).load_async
    total_orders, total_spent = order_stats.value
    total_bookings = bookings_count.value

    profile_data = {
      id: customer.id,
      customer_type: "individual", # Default customer type since column doesn't exist
      first_name: customer.first_name,
      last_name: customer.last_name,
      middle_name: customer.middle_name,
      full_name: customer.display_name,
      email: customer.email,
      mobile: customer.mobile,
      whatsapp_number: customer.whatsapp_number,
      address: customer.address,
      gender: customer.gender,
      marital_status: customer.marital_status,
      birth_date: customer.birth_date,
      pan_no: customer.pan_no,
      gst_no: customer.gst_no,
      company_name: customer.company_name,
      occupation: customer.occupation,
      annual_income: customer.annual_income,
      nationality: customer.nationality,
      blood_group: customer.blood_group,
      emergency_contact_name: customer.emergency_contact_name,
      emergency_contact_number: customer.emergency_contact_number,
      preferred_language: customer.preferred_language,
      longitude: customer.longitude,
      latitude: customer.latitude,
      notes: customer.notes,
      status: customer.status,
      statistics: {
        total_orders: total_orders,
        total_bookings: total_bookings,
        total_spent: total_spent.to_f,
        member_since: customer.created_at
      },
      recent_activity: {
        orders: recent_orders.map { |order| format_order_data(order, basic: true) },
        bookings: recent_bookings.map { |booking| format_booking_data(booking, basic: true) }
      }
    }

    json_response({
      success: true,
      data: profile_data,
      message: 'Profile retrieved successfully'
    })
  end

  # PUT /api/v1/mobile/ecommerce/profile
  def update_profile
    Rails.logger.info "=== UPDATE PROFILE START ==="
    Rails.logger.info "Current user: #{@current_user.inspect}"
    Rails.logger.info "Params received: #{params.except(:controller, :action).inspect}"

    customer = request_customer
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    Rails.logger.info "Customer found: #{customer.email}"

    # Handle both 'customer' and 'ecommerce' parameter formats for flexibility
    profile_params = if params[:customer].present?
      params.require(:customer).permit(
        :first_name, :last_name, :middle_name, :mobile, :whatsapp_number,
        :address, :gender, :marital_status, :birth_date, :pan_no, :gst_no,
        :company_name, :occupation, :annual_income, :nationality, :blood_group,
        :emergency_contact_name, :emergency_contact_number, :preferred_language,
        :longitude, :latitude, :notes
      )
    elsif params[:ecommerce].present?
      params.require(:ecommerce).permit(
        :first_name, :last_name, :middle_name, :mobile, :whatsapp_number,
        :address, :gender, :marital_status, :birth_date, :pan_no, :gst_no,
        :company_name, :occupation, :annual_income, :nationality, :blood_group,
        :emergency_contact_name, :emergency_contact_number, :preferred_language,
        :longitude, :latitude, :notes
      )
    else
      # Handle direct parameters (backwards compatibility)
      params.permit(
        :first_name, :last_name, :middle_name, :mobile, :whatsapp_number,
        :address, :gender, :marital_status, :birth_date, :pan_no, :gst_no,
        :company_name, :occupation, :annual_income, :nationality, :blood_group,
        :emergency_contact_name, :emergency_contact_number, :preferred_language,
        :longitude, :latitude, :notes
      )
    end

    if customer.update(profile_params)
      json_response({
        success: true,
        data: {
          id: customer.id,
          first_name: customer.first_name,
          last_name: customer.last_name,
          middle_name: customer.middle_name,
          full_name: customer.display_name,
          email: customer.email,
          mobile: customer.mobile,
          whatsapp_number: customer.whatsapp_number,
          address: customer.address,
          gender: customer.gender,
          marital_status: customer.marital_status,
          birth_date: customer.birth_date,
          pan_no: customer.pan_no,
          gst_no: customer.gst_no,
          company_name: customer.company_name,
          occupation: customer.occupation,
          annual_income: customer.annual_income,
          nationality: customer.nationality,
          blood_group: customer.blood_group,
          emergency_contact_name: customer.emergency_contact_name,
          emergency_contact_number: customer.emergency_contact_number,
          preferred_language: customer.preferred_language,
          longitude: customer.longitude,
          latitude: customer.latitude,
          notes: customer.notes,
          status: customer.status
        },
        message: 'Profile updated successfully'
      })
    else
      json_response({
        success: false,
        message: 'Profile update failed',
        errors: customer.errors.full_messages
      }, :unprocessable_entity)
    end
  end

  # GET /api/v1/mobile/ecommerce/search
  def search
    query = params[:query] || params[:q] || params[:search]
    if query.blank?
      return json_response({
        success: false,
        message: 'Search query is required',
        data: {
          products: [],
          search_query: query,
          pagination: {
            current_page: 1,
            per_page: 20,
            total_count: 0,
            total_pages: 0,
            has_next_page: false,
            has_prev_page: false
          }
        }
      }, :bad_request)
    end

    page = params[:page]&.to_i || 1
    per_page = params[:per_page]&.to_i || 20
    per_page = [per_page, 50].min

    begin
      @products = Product.active.available_for_sale.search(query)

      # Apply additional filters
      @products = @products.where(category_id: params[:category_id]) if params[:category_id].present?
      @products = @products.where('price >= ?', params[:min_price]) if params[:min_price].present?
      @products = @products.where('price <= ?', params[:max_price]) if params[:max_price].present?

      # Apply sorting
      case params[:sort_by]
      when 'price_low' then @products = @products.order(:price)
      when 'price_high' then @products = @products.order(price: :desc)
      when 'name' then @products = @products.order(:name)
      when 'newest' then @products = @products.recent
      when 'rating'
        @products = @products.joins(:product_reviews)
                             .group('products.id')
                             .order('AVG(product_reviews.rating) DESC NULLS LAST')
      else
        @products = @products.by_stock_availability
      end

      count_result = @products.async_count # overlaps with the page-id query below

      page_ids = @products.offset((page - 1) * per_page).limit(per_page).pluck(:id)
      count_result = count_result.value
      total_count = count_result.is_a?(Hash) ? count_result.size : count_result
      products_data = fetch_products_for_listing(page_ids).map { |product| format_product_data(product) }

      json_response({
        success: true,
        data: {
          products: products_data,
          search_query: query,
          pagination: {
            current_page: page,
            per_page: per_page,
            total_count: total_count,
            total_pages: (total_count.to_f / per_page).ceil,
            has_next_page: page < (total_count.to_f / per_page).ceil,
            has_prev_page: page > 1
          },
          applied_filters: {
            category_id: params[:category_id],
            min_price: params[:min_price],
            max_price: params[:max_price],
            sort_by: params[:sort_by]
          }
        },
        message: "Found #{total_count} products for '#{query}'"
      })
    rescue => e
      Rails.logger.error "Search API Error: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      json_response({
        success: false,
        message: 'An error occurred while searching products',
        data: {
          products: [],
          search_query: query,
          pagination: {
            current_page: page,
            per_page: per_page,
            total_count: 0,
            total_pages: 0,
            has_next_page: false,
            has_prev_page: false
          }
        }
      }, :internal_server_error)
    end
  end

  # GET /api/v1/mobile/ecommerce/featured_products
  def featured_products
    limit = params[:limit]&.to_i || 5
    limit = [limit, 10].min

    begin
      products_data = Rails.cache.fetch(MobileApiCache.featured_products_key(limit), expires_in: MobileApiCache::PRODUCT_TTL) do
        with_product_listing_preloads(Product.active.available_for_sale)
          .order(created_at: :desc)
          .limit(limit)
          .map { |product| format_product_data(product) }
      end

      json_response({
        success: true,
        data: {
          products: products_data,
          total_count: products_data.length,
          limit: limit,
          message_info: "Showing #{products_data.length} most recent products that came to market"
        },
        message: "Top #{products_data.length} recent products retrieved successfully"
      })
    rescue => e
      Rails.logger.error "Featured Products API Error: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      json_response({
        success: false,
        message: 'Unable to retrieve featured products',
        error: e.message,
        data: { products: [], total_count: 0, limit: limit }
      }, :internal_server_error)
    end
  end

  # GET /api/v1/mobile/ecommerce/filters
  def filters
    filter_data = Rails.cache.fetch(MobileApiCache.filters_key, expires_in: MobileApiCache::FILTER_TTL) do
      categories = Category.active.ordered.pluck(:id, :name)
      min_price = Product.active.minimum(:price) || 0
      max_price = Product.active.maximum(:price) || 10000
      brands = Product.active.distinct.where.not(brand: [nil, '']).pluck(:brand) rescue []

      {
        categories: categories.map { |id, name| { id: id, name: name } },
        price_range: {
          min: min_price.to_f,
          max: max_price.to_f,
          suggested_ranges: [
            { label: 'Under ₹500', min: 0, max: 500 },
            { label: '₹500 - ₹1000', min: 500, max: 1000 },
            { label: '₹1000 - ₹5000', min: 1000, max: 5000 },
            { label: '₹5000 - ₹10000', min: 5000, max: 10000 },
            { label: 'Above ₹10000', min: 10000, max: nil }
          ]
        },
        brands: brands,
        sort_options: [
          { key: 'newest', label: 'Newest First' },
          { key: 'price_low', label: 'Price: Low to High' },
          { key: 'price_high', label: 'Price: High to Low' },
          { key: 'name', label: 'Name A-Z' },
          { key: 'rating', label: 'Highest Rated' }
        ]
      }
    end

    json_response({ success: true, data: filter_data, message: 'Filter options retrieved successfully' })
  end

  # GET /api/v1/mobile/ecommerce/products/:id
  def product_details
    begin
      product_data = Rails.cache.fetch(MobileApiCache.product_detail_key(params[:id]), expires_in: MobileApiCache::PRODUCT_TTL) do
        # :approved_reviews included alongside :product_reviews — they're
        # separate (differently-scoped) associations on Product, and
        # format_product_data's average_rating/total_reviews read the
        # former; without it those fired their own queries despite
        # :product_reviews already being preloaded.
        product = Product.active.includes(:category, :product_reviews, :approved_reviews, :product_variants, image_attachment: :blob, additional_images_attachments: :blob).find(params[:id])

        # Ids filtered/limited by the plain .in_stock scope first (its
        # GROUP BY/HAVING can't coexist with with_product_listing_preloads'
        # custom cached_stock SELECT in one query — same constraint as
        # fetch_products_for_listing below), then re-fetched with the same
        # cached_stock/rating/image preloads used by the listing endpoints
        # so format_product_data doesn't fire 3+ queries per related product.
        related_product_ids = Product.active.in_stock
                                     .where(category_id: product.category_id)
                                     .where.not(id: product.id)
                                     .limit(5).pluck(:id)
        related_products = with_product_listing_preloads(Product.where(id: related_product_ids))

        recent_reviews = product.product_reviews.approved.recent.limit(10).includes(:customer)

        format_product_data(product).merge({
          related_products: related_products.map { |p| format_product_data(p) },
          reviews: recent_reviews.map do |review|
            {
              id: review.id,
              rating: review.rating,
              comment: review.comment,
              reviewer_name: review.reviewer_name || review.customer&.display_name,
              verified_purchase: review.verified_purchase?,
              helpful_count: review.helpful_count || 0,
              created_at: review.created_at
            }
          end,
          delivery_info: {
            available_locations: ['All India'],
            estimated_delivery: '3-5 business days',
            shipping_charges: 'Free shipping above ₹500'
          }
        })
      end

      json_response({ success: true, data: product_data, message: 'Product details retrieved successfully' })
    rescue ActiveRecord::RecordNotFound
      json_response({ success: false, message: 'Product not found' }, :not_found)
    end
  end

  # POST /api/v1/mobile/ecommerce/products/:id/check_delivery
  def check_delivery
    @product = Product.find(params[:id])
    pincode = params[:pincode]

    return json_response({ success: false, message: 'Pincode is required' }, :bad_request) if pincode.blank?

    # Check if product can be delivered to pincode
    delivery_info = @product.delivery_info_for(pincode)
    free_info = DeliveryCharge.free_delivery_info_for(DeliveryCharge.for_pincode(pincode.to_s.strip), request_order_amount)

    json_response({
      success: true,
      data: {
        product_id: @product.id,
        pincode: pincode,
        deliverable: delivery_info[:deliverable],
        estimated_days: delivery_info[:delivery_days],
        delivery_charge: delivery_info[:delivery_charge].to_f,
        message: delivery_info[:deliverable] ?
          "Delivery available in #{delivery_info[:delivery_days]} days" :
          "Delivery not available in this area"
      }.merge(free_info),
      message: delivery_info[:deliverable] ? 'Delivery available' : 'Delivery not available'
    })
  rescue ActiveRecord::RecordNotFound
    json_response({ success: false, message: 'Product not found' }, :not_found)
  end

  # POST /api/v1/mobile/ecommerce/check_delivery
  def check_delivery_by_pincode
    pincode = params[:pincode].to_s.strip
    return json_response({ success: false, message: 'Pincode is required' }, :bad_request) if pincode.blank?

    charge_record = DeliveryCharge.for_pincode(pincode)
    deliverable = charge_record.present?
    order_amount = request_order_amount

    json_response({
      success: true,
      data: {
        pincode: pincode,
        deliverable: deliverable,
        delivery_charge: deliverable ? charge_record.charge_amount.to_f : nil,
        area: deliverable ? charge_record.area : nil,
        message: deliverable ? "Delivery available to #{pincode}" : "Delivery not available to this pincode"
      }.merge(DeliveryCharge.free_delivery_info_for(charge_record, order_amount)),
      message: deliverable ? 'Delivery available' : 'Delivery not available'
    })
  end

  # POST /api/v1/mobile/ecommerce/subscriptions
  def create_subscription
    customer = @current_user if @current_user.is_a?(Customer)
    return render json: { success: false, message: 'Customer not found' }, status: :not_found unless customer

    subscription_params = params.require(:subscription).permit(
      :product_id, :frequency, :start_date, :end_date,
      :quantity, :delivery_time, :delivery_address, :pincode,
      :latitude, :longitude, :notes
    )

    # Validate pincode first
    pincode_validation = validate_pincode(subscription_params[:pincode])
    unless pincode_validation[:valid]
      return render json: {
        success: false,
        message: 'Invalid pincode or delivery not available',
        error_details: pincode_validation
      }, status: :unprocessable_entity
    end

    # Map mobile API params to MilkSubscription params
    milk_subscription_params = {
      customer_id: customer.id,
      product_id: subscription_params[:product_id],
      quantity: subscription_params[:quantity] || 1,
      unit: 'ltr', # Default unit for milk subscriptions
      start_date: subscription_params[:start_date],
      end_date: subscription_params[:end_date],
      delivery_time: subscription_params[:delivery_time] || 'morning',
      delivery_pattern: map_frequency_to_pattern(subscription_params[:frequency]),
      is_active: true,
      status: 'active'
    }

    @subscription = MilkSubscription.new(milk_subscription_params)

    if @subscription.save
      render json: {
        success: true,
        data: format_milk_subscription_data(@subscription),
        message: 'Subscription created successfully'
      }, status: :created
    else
      render json: {
        success: false,
        message: 'Subscription creation failed',
        errors: @subscription.errors.full_messages
      }, status: :unprocessable_entity
    end
  end

  # GET /api/v1/mobile/ecommerce/subscriptions
  def subscriptions
    customer = @current_user if @current_user.is_a?(Customer)
    return render json: { success: false, message: 'Customer not found' }, status: :not_found unless customer

    page = params[:page]&.to_i || 1
    per_page = params[:per_page]&.to_i || 20
    per_page = [per_page, 50].min

    # :customer included even though every row belongs to the same already-
    # loaded `customer` — format_milk_subscription_data reads
    # subscription.customer per row, and without this Rails re-queries the
    # same customer once per subscription on the page.
    @subscriptions = MilkSubscription.where(customer: customer).includes(:customer, :product, :milk_delivery_tasks)

    # Filter by status if provided
    @subscriptions = @subscriptions.where(status: params[:status]) if params[:status].present?

    total_count = @subscriptions.async_count # overlaps with the page query below
    @subscriptions = @subscriptions.offset((page - 1) * per_page).limit(per_page)

    subscriptions_data = @subscriptions.map { |subscription| format_milk_subscription_data(subscription) }
    total_count = total_count.value

    render json: {
      success: true,
      data: {
        subscriptions: subscriptions_data,
        pagination: {
          current_page: page,
          per_page: per_page,
          total_count: total_count,
          total_pages: (total_count.to_f / per_page).ceil,
          has_next_page: page < (total_count.to_f / per_page).ceil,
          has_prev_page: page > 1
        }
      },
      message: 'Subscriptions retrieved successfully'
    }
  end

  # GET /api/v1/mobile/ecommerce/subscriptions/:id
  def subscription_details
    customer = @current_user if @current_user.is_a?(Customer)
    return render json: { success: false, message: 'Customer not found' }, status: :not_found unless customer

    @subscription = MilkSubscription.where(customer: customer).includes(:customer, :product, :milk_delivery_tasks).find(params[:id])

    # Get recent delivery tasks from this subscription — includes
    # delivery_person since it's re-queried below per task and was firing
    # up to 10 extra round trips (one per task) without this.
    recent_tasks = @subscription.milk_delivery_tasks.order(delivery_date: :desc).limit(10).includes(:delivery_person)

    subscription_data = format_milk_subscription_data(@subscription)
    subscription_data[:recent_delivery_tasks] = recent_tasks.map do |task|
      {
        id: task.id,
        delivery_date: task.delivery_date,
        quantity: task.quantity,
        status: task.status,
        completed_at: task.completed_at,
        delivery_person: task.delivery_person ? {
          id: task.delivery_person.id,
          name: "#{task.delivery_person.first_name} #{task.delivery_person.last_name}".strip
        } : nil
      }
    end

    render json: {
      success: true,
      data: subscription_data,
      message: 'Subscription details retrieved successfully'
    }
  rescue ActiveRecord::RecordNotFound
    render json: { success: false, message: 'Subscription not found' }, status: :not_found
  end

  # PUT /api/v1/mobile/ecommerce/subscriptions/:id/pause
  def pause_subscription
    customer = @current_user if @current_user.is_a?(Customer)
    return render json: { success: false, message: 'Customer not found' }, status: :not_found unless customer

    @subscription = MilkSubscription.where(customer: customer).includes(:customer, :product).find(params[:id])

    if @subscription.status == 'active'
      @subscription.update!(status: 'paused')
      render json: {
        success: true,
        data: format_milk_subscription_data(@subscription),
        message: 'Subscription paused successfully'
      }
    else
      render json: {
        success: false,
        message: "Cannot pause subscription. Current status: #{@subscription.status}"
      }, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotFound
    render json: { success: false, message: 'Subscription not found' }, status: :not_found
  end

  # PUT /api/v1/mobile/ecommerce/subscriptions/:id/resume
  def resume_subscription
    customer = @current_user if @current_user.is_a?(Customer)
    return render json: { success: false, message: 'Customer not found' }, status: :not_found unless customer

    @subscription = MilkSubscription.where(customer: customer).includes(:customer, :product).find(params[:id])

    if @subscription.status == 'paused'
      @subscription.update!(status: 'active')
      render json: {
        success: true,
        data: format_milk_subscription_data(@subscription),
        message: 'Subscription resumed successfully'
      }
    else
      render json: {
        success: false,
        message: "Cannot resume subscription. Current status: #{@subscription.status}"
      }, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotFound
    render json: { success: false, message: 'Subscription not found' }, status: :not_found
  end

  # PUT /api/v1/mobile/ecommerce/subscriptions/:id/cancel
  def cancel_subscription
    customer = @current_user if @current_user.is_a?(Customer)
    return render json: { success: false, message: 'Customer not found' }, status: :not_found unless customer

    @subscription = MilkSubscription.where(customer: customer).includes(:customer, :product).find(params[:id])

    unless @subscription.status == 'cancelled'
      @subscription.update!(status: 'cancelled')
      render json: {
        success: true,
        data: format_milk_subscription_data(@subscription),
        message: 'Subscription cancelled successfully'
      }
    else
      render json: {
        success: false,
        message: 'Subscription is already cancelled'
      }, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotFound
    render json: { success: false, message: 'Subscription not found' }, status: :not_found
  end

  # GET /api/v1/mobile/ecommerce/banners
  def banners
    location = params[:location] || 'home'

    banners_data = Rails.cache.fetch(MobileApiCache.banners_key(location), expires_in: MobileApiCache::BANNER_TTL) do
      Banner.active.current.by_location(location).ordered.map do |banner|
        {
          id: banner.id,
          title: banner.title,
          description: banner.description,
          image_url: banner.main_image_url,
          thumbnail_url: banner.cloudinary_thumbnail_url,
          redirect_link: banner.redirect_link,
          display_location: banner.display_location,
          display_order: banner.display_order,
          display_start_date: banner.display_start_date,
          display_end_date: banner.display_end_date,
          is_active: banner.active?,
          has_image: banner.has_image?
        }
      end
    end

    render json: {
      success: true,
      data: { banners: banners_data, total_count: banners_data.length, location: location },
      message: 'Banners retrieved successfully'
    }
  end

  # GET /api/v1/mobile/ecommerce/delivery/check-pincode/:pincode
  def check_pincode
    pincode = params[:pincode]
    return json_response({ success: false, message: 'Pincode is required' }, :bad_request) if pincode.blank?

    validation_result = validate_pincode(pincode)

    json_response({
      success: validation_result[:valid],
      data: validation_result,
      message: validation_result[:valid] ? 'Pincode is serviceable' : 'Pincode not serviceable'
    })
  end

  # POST /api/v1/mobile/ecommerce/delivery/validate
  def validate_delivery
    # Handle both direct parameters and nested parameters
    pincode = params[:pincode] || params.dig(:ecommerce, :pincode)
    product_ids = params[:product_ids] || params.dig(:ecommerce, :product_ids) || [params[:product_id] || params.dig(:ecommerce, :product_id)].compact
    delivery_date = params[:delivery_date] || params.dig(:ecommerce, :delivery_date)

    return json_response({ success: false, message: 'Pincode and Product IDs are required' }, :bad_request) if pincode.blank? || product_ids.blank?

    begin
      pincode_validation = validate_pincode(pincode)

      unless pincode_validation[:valid]
        return json_response({
          success: false,
          data: {
            pincode: pincode,
            pincode_valid: false,
            location_info: pincode_validation,
            delivery_available: false,
            products: []
          },
          message: 'Invalid pincode'
        })
      end

      # Process each product
      products_results = []
      all_deliverable = true
      unavailable_products = []

      # Batch-loaded once instead of one Product.find per id, and
      # stock_batches preloaded so in_stock?/stock (via
      # cached_total_batch_stock) don't each fire their own query per
      # product below.
      products_by_id = Product.where(id: product_ids).includes(:stock_batches).index_by(&:id)

      product_ids.each do |product_id|
        begin
          product = products_by_id[product_id.to_i] || raise(ActiveRecord::RecordNotFound)

          # Check product availability and delivery rules
          delivery_info = product.delivery_info_for(pincode)
          stock_available = product.in_stock?

          product_result = {
            product_id: product.id,
            product_name: product.name,
            product_sku: product.sku,
            price: product.selling_price.to_f,
            stock_available: stock_available,
            stock_quantity: product.stock,
            delivery_available: delivery_info[:deliverable] && stock_available,
            estimated_delivery_days: delivery_info[:delivery_days],
            delivery_charge: delivery_info[:delivery_charge].to_f,
            reasons: []
          }

          unless stock_available
            product_result[:reasons] << 'Product is out of stock'
            all_deliverable = false
            unavailable_products << product_result
          end

          unless delivery_info[:deliverable]
            product_result[:reasons] << 'Delivery not available in this area'
            all_deliverable = false
            unavailable_products << product_result
          end

          products_results << product_result

        rescue ActiveRecord::RecordNotFound
          product_result = {
            product_id: product_id,
            product_name: 'Unknown',
            product_sku: nil,
            price: 0,
            stock_available: false,
            stock_quantity: 0,
            delivery_available: false,
            estimated_delivery_days: 0,
            delivery_charge: 0,
            reasons: ['Product not found']
          }

          products_results << product_result
          unavailable_products << product_result
          all_deliverable = false
        end
      end

      # Prepare response data
      response_data = {
        pincode: pincode,
        delivery_date: delivery_date,
        pincode_valid: true,
        location_info: pincode_validation || { pincode: pincode, valid: true },
        overall_delivery_available: all_deliverable,
        products: products_results,
        unavailable_products: unavailable_products,
        summary: {
          total_products: products_results.length,
          deliverable_products: products_results.count { |p| p[:delivery_available] },
          unavailable_products: unavailable_products.length,
          total_delivery_charge: products_results.sum { |p| p[:delivery_charge] }
        }
      }.merge(DeliveryCharge.free_delivery_info_for(DeliveryCharge.for_pincode(pincode.to_s.strip), request_order_amount))

      message = if all_deliverable
        "All products can be delivered to #{pincode}"
      else
        "#{unavailable_products.length} out of #{products_results.length} products cannot be delivered to #{pincode}"
      end

      json_response({
        success: all_deliverable,
        data: response_data,
        message: message
      })

    rescue => e
      Rails.logger.error "Delivery validation error: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      json_response({
        success: false,
        message: 'An error occurred while validating delivery',
        error: e.message
      }, :internal_server_error)
    end
  end

  # POST /api/v1/mobile/ecommerce/location/save
  def save_location
    customer = request_customer
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    latitude = params[:latitude]
    longitude = params[:longitude]
    address = params[:address]
    pincode = params[:pincode]

    return json_response({ success: false, message: 'Latitude and longitude are required' }, :bad_request) if latitude.blank? || longitude.blank?

    update_params = {
      latitude: latitude,
      longitude: longitude,
      location_obtained_at: Time.current
    }

    update_params[:address] = address if address.present?
    # Note: Customer model doesn't have pincode column, so we don't store it

    if customer.update(update_params)
      json_response({
        success: true,
        data: {
          customer_id: customer.id,
          latitude: customer.latitude.to_f,
          longitude: customer.longitude.to_f,
          address: customer.address,
          pincode: pincode, # Return the provided pincode parameter
          location_saved_at: customer.location_obtained_at
        },
        message: 'Location saved successfully'
      })
    else
      json_response({
        success: false,
        message: 'Failed to save location',
        errors: customer.errors.full_messages
      }, :unprocessable_entity)
    end
  end

  # POST /api/v1/mobile/ecommerce/delivery_charges
  def delivery_charges
    pincode = params[:pincode]
    address = params[:address]

    begin
      # Validate required parameters
      if pincode.blank?
        return json_response({
          success: false,
          message: 'Pincode is required',
          error: 'Missing pincode parameter'
        }, :unprocessable_entity)
      end

      # Sanitize pincode (remove any non-numeric characters)
      sanitized_pincode = pincode.to_s.gsub(/[^0-9]/, '')

      # Validate pincode format (should be 6 digits)
      unless sanitized_pincode.match?(/^\d{6}$/)
        return json_response({
          success: false,
          message: 'Invalid pincode format. Pincode should be 6 digits.',
          error: 'Invalid pincode format',
          data: {
            pincode: sanitized_pincode,
            address: address,
            delivery_charge: 0.0,
            is_deliverable: false
          }
        }, :unprocessable_entity)
      end

      # Find delivery charge for the pincode
      delivery_charge_record = DeliveryCharge.for_pincode(sanitized_pincode)
      free_info = DeliveryCharge.free_delivery_info_for(delivery_charge_record, request_order_amount)

      if delivery_charge_record
        # Pincode is deliverable
        json_response({
          success: true,
          message: 'Delivery charges calculated successfully',
          data: {
            pincode: sanitized_pincode,
            address: address,
            area: delivery_charge_record.area,
            delivery_charge: delivery_charge_record.charge_amount,
            formatted_charge: delivery_charge_record.formatted_charge,
            is_deliverable: true,
            delivery_available: true
          }.merge(free_info)
        })
      else
        # Pincode not available for delivery
        json_response({
          success: false,
          message: 'Delivery not available for this pincode',
          error: 'Pincode not serviceable',
          data: {
            pincode: sanitized_pincode,
            address: address,
            delivery_charge: 0.0,
            is_deliverable: false,
            delivery_available: false,
            suggested_message: "We don't currently deliver to pincode #{sanitized_pincode}. Please contact support for more information."
          }.merge(free_info)
        }, :unprocessable_entity)
      end

    rescue => e
      Rails.logger.error "Delivery Charges API Error: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")

      json_response({
        success: false,
        message: 'An error occurred while calculating delivery charges',
        error: e.message,
        data: {
          pincode: pincode,
          address: address,
          delivery_charge: 0.0,
          is_deliverable: false
        }
      }, :internal_server_error)
    end
  end

  # POST /api/v1/mobile/ecommerce/checkout/cart_order
  def cart_order
    booking_params = params.require(:booking).permit(
      :customer_id, :customer_name, :customer_email, :customer_phone,
      :delivery_address, :payment_method, :pincode, :latitude, :longitude, :notes,
      booking_items_attributes: [:product_id, :product_variant_id, :quantity, :price]
    )

    # Resolve customer: prefer customer_id param, fall back to authenticated user
    customer = if booking_params[:customer_id].present?
      Customer.find_by(id: booking_params[:customer_id])
    else
      @current_user.is_a?(Customer) ? @current_user : nil
    end
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer

    cart_items = booking_params[:booking_items_attributes]
    return json_response({ success: false, message: 'Cart is empty' }, :bad_request) if cart_items.blank?

    # Batch-load every product referenced in the cart in one query (was a
    # Product.find per item).
    cart_product_ids = cart_items.map { |item| (item[:product_id] || item['product_id']).to_i }.uniq
    products_by_id = Product.where(id: cart_product_ids).index_by(&:id)

    payment_method = booking_params[:payment_method].presence || 'cod'
    pincode  = booking_params[:pincode]
    booking = nil

    # Look up delivery charge for this pincode; free delivery (if enabled
    # for the pincode) is applied once the cart total is known, below.
    delivery_charge_record = pincode.present? ? DeliveryCharge.for_pincode(pincode.to_s.strip) : nil
    free_info = nil

    ActiveRecord::Base.transaction do
      booking = Booking.new(
        customer: customer,
        booking_number: "BK#{Date.current.strftime('%Y%m%d')}#{rand(1000..9999)}",
        booking_date: Time.current,
        payment_method: payment_method,
        customer_name: booking_params[:customer_name].presence || customer.display_name,
        customer_email: booking_params[:customer_email].presence || customer.email,
        customer_phone: booking_params[:customer_phone].presence || customer.mobile,
        delivery_address: booking_params[:delivery_address],
        notes: booking_params[:notes],
        payment_status: :unpaid,
        status: payment_method == 'cod' ? 'confirmed' : 'draft',
        booked_by: 'mobile_api',
        skip_stock_check: true
      )

      total_amount = 0
      cart_items.each do |item|
        product    = products_by_id[(item[:product_id] || item['product_id']).to_i]
        variant_id = item[:product_variant_id] || item['product_variant_id']
        quantity   = (item[:quantity] || item['quantity']).to_f
        price      = (item[:price] || item['price']).to_f
        booking.booking_items.build(product: product, product_variant_id: variant_id, quantity: quantity, price: price)
        total_amount += price * quantity
      end

      free_info = DeliveryCharge.free_delivery_info_for(delivery_charge_record, total_amount)
      delivery_charge_amount = delivery_charge_record ? delivery_charge_record.effective_charge_for(total_amount) : 0.0

      booking.subtotal = total_amount
      booking.total_amount = total_amount
      booking.shipping_charges = delivery_charge_amount if delivery_charge_amount > 0
      booking.save!
      booking.calculate_totals
      booking.save!

      # Save location data to customer if provided
      latitude = booking_params[:latitude]
      longitude = booking_params[:longitude]
      if latitude.present? || longitude.present?
        customer_updates = { location_obtained_at: Time.current }
        customer_updates[:latitude]  = latitude  if latitude.present?
        customer_updates[:longitude] = longitude if longitude.present?
        customer.update!(customer_updates)
      end
    end

    if payment_method == 'cod'
      return json_response({
        success: true,
        message: 'Order placed successfully! Pay on delivery.',
        booking_number: booking.booking_number,
        booking_id: booking.id,
        subtotal: booking.subtotal.to_f,
        delivery_charge: booking.shipping_charges.to_f,
        total_amount: booking.total_amount.to_f,
        payment_method: 'cod',
        items: booking_items_data(booking)
      }.merge(free_info || {}))
    end

    razorpay_response = RazorpayService.start_checkout(booking)

    unless razorpay_response[:success]
      booking.mark_payment_failed!(razorpay_response[:message])
      return json_response({ success: false, message: razorpay_response[:message] || 'Payment gateway error. Please try again.' }, :unprocessable_entity)
    end

    json_response({
      success: true,
      message: 'Payment order created. Complete payment using the Razorpay SDK.',
      booking_number: booking.booking_number,
      booking_id: booking.id,
      total_amount: booking.total_amount.to_f,
      payment_method: 'razorpay',
      razorpay: razorpay_response[:checkout].except(:return_url),
      razorpay_order_id: booking.razorpay_order_id,
      redirect_to_payment: true,
      delivery_charge: booking.shipping_charges.to_f,
      items: booking_items_data(booking)
    }.merge(free_info || {}))
  rescue ActiveRecord::RecordNotFound
    json_response({ success: false, message: 'Product not found in cart' }, :unprocessable_entity)
  rescue ActiveRecord::RecordInvalid => e
    json_response({ success: false, message: e.message }, :unprocessable_entity)
  rescue => e
    Rails.logger.error "Mobile cart_order error: #{e.message}\n#{e.backtrace.first(3).join("\n")}"
    json_response({ success: false, message: 'An unexpected error occurred' }, :internal_server_error)
  end

  # GET /api/v1/mobile/ecommerce/bookings/:id/payment_status
  def payment_status
    customer = @current_user
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer.is_a?(Customer)

    booking = customer.bookings.find_by(id: params[:id])
    return json_response({ success: false, message: 'Booking not found' }, :not_found) unless booking

    json_response({
      success: true,
      data: {
        booking_id: booking.id,
        booking_number: booking.booking_number,
        status: booking.status,
        payment_status: booking.payment_status,
        payment_method: booking.payment_method,
        payment_gateway: booking.payment_gateway,
        razorpay_order_id: booking.razorpay_order_id,
        razorpay_payment_id: booking.razorpay_payment_id,
        total_amount: booking.total_amount.to_f,
        payment_initiated_at: booking.payment_initiated_at,
        payment_completed_at: booking.payment_completed_at,
        is_paid: booking.payment_successful?,
        is_pending: booking.payment_pending?
      },
      message: if booking.payment_successful?
                 'Payment completed successfully'
               elsif booking.payment_pending?
                 'Payment is pending'
               else
                 'Payment status retrieved'
               end
    })
  end

  # POST /api/v1/mobile/ecommerce/verify_payment
  def verify_payment
    customer = @current_user
    return json_response({ success: false, message: 'Customer not found' }, :not_found) unless customer.is_a?(Customer)

    return json_response({ success: false, message: 'booking_id is required' }, :bad_request) if params[:booking_id].blank?

    booking = customer.bookings.find_by(id: params[:booking_id])
    return json_response({ success: false, message: 'Booking not found' }, :not_found) unless booking

    if booking.payment_successful?
      return json_response({
        success: true,
        data: payment_result_data(booking),
        message: 'Payment already completed'
      })
    end

    # Query Razorpay for current order status
    RazorpayService.confirm(booking.razorpay_order_id) if booking.razorpay_order_id.present?

    booking.reload

    json_response({
      success: booking.payment_successful?,
      data: payment_result_data(booking),
      message: booking.payment_successful? ? 'Payment verified successfully' : 'Payment not yet completed'
    })
  rescue => e
    Rails.logger.error "Mobile verify_payment error: #{e.message}"
    json_response({ success: false, message: 'Unable to verify payment' }, :internal_server_error)
  end

  private

  # Optional cart/order amount sent by the app so delivery endpoints can
  # return the charge after free delivery is applied. nil when not sent.
  def request_order_amount
    raw = params[:order_amount].presence || params.dig(:ecommerce, :order_amount).presence
    raw.nil? ? nil : raw.to_f
  end

  # Per-product active stock, aggregated once instead of once per product —
  # format_product_data calls in_stock?/low_stock?/stock_status per product,
  # which would otherwise each fire a stock_batches SUM query (same fix as
  # HomeController's stock_subquery/cached_stock pattern).
  # Associations Product#images reads, so order item images cost no extra queries.
  ORDER_ITEM_PRODUCT_PRELOADS = [{ image_attachment: :blob }, { additional_images_attachments: :blob }].freeze

  # The customer this request acts for. Customer tokens already resolved to a
  # Customer in authenticate_customer! (no second lookup); other token roles
  # fall back to the email match, but never match on a blank email — that
  # would pick an arbitrary customer who also has no email.
  def request_customer
    return current_customer if current_customer

    email = @current_user&.email
    Customer.find_by(email: email) if email.present?
  end

  # Product#images returns URL strings (R2/Cloudinary) or attachments.
  def order_item_image_url(product)
    image = product&.images&.first
    return image if image.nil? || image.is_a?(String)

    url_for(image)
  end

  def stock_subquery
    StockBatch.where(status: 'active')
              .where('quantity_remaining > 0')
              .select('product_id, SUM(quantity_remaining) AS total_stock')
              .group(:product_id)
  end

  # Adds the cached_stock column/join plus review + image-attachment preloads
  # that format_product_data needs, so rendering a page of products doesn't
  # fire per-product queries for stock, average_rating/total_reviews, or the
  # ActiveStorage fallback in images_attached?/images.
  def with_product_listing_preloads(scope)
    scope.select("products.*, COALESCE(sq.total_stock, 0) AS cached_stock")
         .joins("LEFT JOIN (#{stock_subquery.to_sql}) sq ON sq.product_id = products.id")
         # Single-row associations JOINed into the same query (1 round trip
         # instead of 3); has_many ones stay as separate preloads.
         .eager_load(:category, image_attachment: :blob)
         .preload(:product_variants, :approved_reviews, additional_images_attachments: :blob)
  end

  # Re-fetches a page of products (by id, already filtered/sorted/paginated
  # by the caller) with the listing preloads applied. Kept as a separate
  # query from the filter/count/sort scope on purpose: the cached_stock
  # LEFT JOIN + custom .select can't coexist with the 'rating' sort's
  # .group('products.id') in the same query (Rails' .count breaks when a
  # custom .select and .group are both present), so counting/sorting happens
  # against the plain scope and only this final, already-small page of ids
  # gets the extra preloads — .to_a.index_by/.values_at instead of .where
  # + .order(id: page_ids) keeps the caller's sort order intact.
  def fetch_products_for_listing(page_ids)
    return [] if page_ids.blank?

    products_by_id = with_product_listing_preloads(Product.where(id: page_ids)).index_by(&:id)
    page_ids.filter_map { |id| products_by_id[id] }
  end

  def payment_result_data(booking)
    {
      booking_id: booking.id,
      booking_number: booking.booking_number,
      status: booking.status,
      payment_status: booking.payment_status,
      razorpay_order_id: booking.razorpay_order_id,
      razorpay_payment_id: booking.razorpay_payment_id,
      total_amount: booking.total_amount.to_f,
      payment_completed_at: booking.payment_completed_at,
      is_paid: booking.payment_successful?
    }
  end

  def set_category
    @category = Category.find(params[:id] || params[:category_id])
  rescue ActiveRecord::RecordNotFound
    json_response({ success: false, message: 'Category not found' }, :not_found)
  end

  def set_product
    @product = Product.active.find(params[:id] || params[:product_id])
  rescue ActiveRecord::RecordNotFound
    json_response({ success: false, message: 'Product not found' }, :not_found)
  end

  def format_product_data(product)
    has_variants = product.has_multiple_quantities? && product.product_variants.any?
    default_variant = has_variants ? (product.product_variants.find(&:is_default?) || product.product_variants.min_by(&:weight)) : nil
    # Every image from admin manage_images; ActiveStorage paths made absolute
    gallery = product.gallery_urls.map { |u| u.start_with?('/') ? "#{request.base_url}#{u}" : u.gsub(' ', '%20') }

    base = {
      id: product.id,
      name: product.name,
      description: product.description,
      price: product.price.to_f,
      discount_price: product.discount_price&.to_f,
      selling_price: product.selling_price.to_f,
      final_price: product.final_price_after_discount.to_f,
      discount_percentage: product.discount_percentage,
      discount_type: product.discount_type,
      discount_value: product.discount_value&.to_f,
      original_price: product.original_price&.to_f,
      savings_amount: product.savings_amount.to_f,
      stock: product.stock,
      sku: product.sku,
      unit: product.unit_type,
      weight: product.weight&.to_f,
      dimensions: product.dimensions,
      product_type: product.product_type,
      barcode: product.try(:barcode),
      hsn_code: product.try(:hsn_code),
      tags: product.tags,
      display_order: product.display_order,
      is_subscription_enabled: product.is_subscription_enabled,
      is_occasional_product: product.is_occasional_product,
      gst_enabled: product.gst_enabled,
      gst_percentage: product.gst_percentage&.to_f,
      category: {
        id: product.category_id,
        name: product.category&.name
      },
      image: gallery.first,
      images: gallery,
      images_count: gallery.size,
      rating: {
        average: product.average_rating.to_f,
        count: product.total_reviews
      },
      is_in_stock: product.in_stock?,
      is_discounted: product.discounted?,
      is_low_stock: product.low_stock?,
      stock_status: product.stock_status,
      created_at: product.created_at,
      updated_at: product.updated_at,

      # Multi-quantity variant fields
      has_multiple_quantities: has_variants,
      display_price: has_variants && default_variant ? default_variant.effective_price.to_f : product.display_price.to_f,
      default_variant_id: default_variant&.id,
      variants: has_variants ? product.product_variants.sort_by(&:weight).map { |v|
        gst_pct = v.gst_percentage.presence&.to_f || product.gst_percentage.to_f || 0
        eff = v.effective_price.to_f
        gst_amt = gst_pct > 0 ? (eff * gst_pct / 100.0).round(2) : 0
        {
          id: v.id,
          label: v.label,
          weight: v.weight.to_f,
          unit: v.unit,
          buying_price: v.buying_price.to_f,
          selling_price: v.selling_price.to_f,
          discount_enabled: v.discount_enabled,
          discount_type: v.discount_type,
          discount_value: v.discount_value&.to_f,
          discount_amount: v.discount_amount&.to_f,
          effective_price: eff,
          gst_percentage: gst_pct,
          gst_amount: gst_amt,
          price_after_discount: eff,
          available_stock: v.available_stock,
          is_default: v.is_default,
          is_in_stock: v.available_stock > 0
        }
      } : []
    }

    base
  end

  def format_booking_data(booking, basic: false)
    delivery_charge = booking.shipping_charges.to_f
    base_data = {
      id: booking.id,
      booking_number: booking.booking_number,
      booking_date: booking.booking_date,
      status: booking.status,
      is_pre_booking: booking.is_pre_booking?,
      pending_pre_booking_approval: booking.pending_pre_booking_approval?,
      payment_status: booking.payment_status,
      payment_method: booking.payment_method,
      subtotal: booking.subtotal.to_f,
      tax_amount: booking.tax_amount.to_f,
      discount_amount: booking.discount_amount&.to_f || 0,
      delivery_charge: delivery_charge,
      delivery_charge_label: delivery_charge > 0 ? "₹#{delivery_charge}" : 'Free',
      total_amount: booking.total_amount.to_f,
      wallet_amount_used: booking.wallet_amount_used.to_f,
      paid_via_wallet: booking.wallet_used?,
      wallet_transaction_id: booking.wallet_transaction_id,
      customer_name: booking.customer_name,
      customer_email: booking.customer_email,
      customer_phone: booking.customer_phone,
      delivery_address: booking.delivery_address,
      notes: booking.notes,
      invoice_number: booking.invoice_number,
      invoice_generated: booking.invoice_generated,
      created_at: booking.created_at,
      updated_at: booking.updated_at
    }

    # Add franchise details for customer view (if booking has franchise)
    if booking.franchise
      base_data[:franchise] = {
        id: booking.franchise.id,
        name: booking.franchise.name,
        contact_person: booking.franchise.contact_person_name,
        mobile: booking.franchise.mobile,
        city: booking.franchise.city
      }
    end

    unless basic
      base_data[:items] = booking_items_data(booking)
    end

    base_data
  end

  def booking_items_data(booking)
    booking.booking_items.map do |item|
      {
        id: item.id,
        product_id: item.product_id,
        product_name: item.product&.name,
        product_sku: item.product&.sku,
        quantity: item.quantity,
        price: item.price.to_f,
        total: item.total.to_f
      }.merge(item.variant_api_data)
    end
  end

  def format_order_data(order, basic: false, include_items: false)
    base_data = {
      id: order.id,
      order_number: order.order_number,
      order_date: order.order_date,
      status: order.status,
      payment_status: order.payment_status,
      payment_method: order.payment_method,
      subtotal: order.subtotal.to_f,
      tax_amount: order.tax_amount.to_f,
      discount_amount: order.discount_amount&.to_f || 0,
      shipping_amount: order.shipping_amount&.to_f || 0,
      total_amount: order.total_amount.to_f,
      customer_name: order.customer_name,
      customer_email: order.customer_email,
      customer_phone: order.customer_phone,
      delivery_address: order.delivery_address,
      tracking_number: order.tracking_number,
      delivered_at: order.delivered_at,
      notes: order.notes,
      created_at: order.created_at,
      updated_at: order.updated_at
    }

    if include_items || !basic
      base_data[:items] = order.order_items.map do |item|
        {
          id: item.id,
          product_id: item.product_id,
          product_name: item.product&.name,
          product_sku: item.product&.sku,
          product_image: order_item_image_url(item.product),
          quantity: item.quantity,
          price: item.price.to_f,
          total: item.total.to_f
        }.merge(item.variant_api_data)
      end
    end

    base_data
  end

  def format_subscription_data(subscription, include_bookings: false)
    base_data = {
      id: subscription.id,
      schedule_type: subscription.schedule_type,
      frequency: subscription.frequency,
      start_date: subscription.start_date,
      end_date: subscription.end_date,
      quantity: subscription.quantity,
      delivery_time: subscription.delivery_time,
      delivery_address: subscription.delivery_address,
      pincode: subscription.pincode,
      latitude: subscription.latitude&.to_f,
      longitude: subscription.longitude&.to_f,
      status: subscription.status,
      next_booking_date: subscription.next_booking_date,
      total_bookings_generated: subscription.total_bookings_generated || 0,
      notes: subscription.notes,
      product: {
        id: subscription.product.id,
        name: subscription.product.name,
        price: subscription.product.selling_price.to_f,
        image: subscription.product.images_attached? ? url_for(subscription.product.images.first) : nil
      },
      created_at: subscription.created_at,
      updated_at: subscription.updated_at
    }

    if include_bookings
      base_data[:bookings_count] = subscription.bookings.count
      base_data[:completed_bookings] = subscription.bookings.where(status: ['delivered', 'completed']).count
    end

    base_data
  end

  def validate_pincode(pincode)
    return { valid: false, error: 'Pincode is required' } if pincode.blank?

    pincode_str = pincode.to_s
    return { valid: false, error: 'Pincode must be 6 digits' } unless pincode_str.match?(/\A\d{6}\z/)

    cached = Rails.cache.read(MobileApiCache.pincode_key(pincode_str))
    return cached if cached

    result = fetch_pincode_from_api(pincode_str)
    # Only cache successful lookups so failures retry next time
    Rails.cache.write(MobileApiCache.pincode_key(pincode_str), result, expires_in: MobileApiCache::PINCODE_TTL) if result[:valid]
    result
  end

  def fetch_pincode_from_api(pincode_str)
    require 'net/http'

    uri = URI("https://api.postalpincode.in/pincode/#{pincode_str}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.open_timeout = 5
    http.read_timeout = 5
    response = http.get(uri.path)

    if response.code == '200'
      data = JSON.parse(response.body)
      if data.is_a?(Array) && data.first && data.first['Status'] == 'Success'
        offices = data.first['PostOffice']
        if offices&.any?
          first = offices.first
          return {
            valid: true, pincode: pincode_str,
            district: first['District'], state: first['State'], country: first['Country'],
            post_offices: offices.map { |po| po['Name'] }, serviceable: true
          }
        end
      end
    end

    { valid: false, error: 'Invalid pincode or area not serviceable', pincode: pincode_str }
  rescue => e
    { valid: false, error: 'Unable to validate pincode at this time', details: e.message }
  end

  def map_frequency_to_pattern(frequency)
    case frequency&.downcase
    when 'daily'
      'daily'
    when 'weekly', 'alternate'
      'alternate'
    when 'specific', 'custom'
      'specific_dates'
    else
      'daily'
    end
  end

  def format_milk_subscription_data(subscription)
    {
      id: subscription.id,
      customer: {
        id: subscription.customer.id,
        name: subscription.customer.display_name,
        email: subscription.customer.email,
        mobile: subscription.customer.mobile
      },
      product: {
        id: subscription.product.id,
        name: subscription.product.name,
        price: subscription.product.selling_price
      },
      quantity: subscription.quantity,
      unit: subscription.unit,
      start_date: subscription.start_date,
      end_date: subscription.end_date,
      delivery_time: subscription.delivery_time,
      delivery_pattern: subscription.delivery_pattern,
      status: subscription.status,
      is_active: subscription.is_active,
      created_at: subscription.created_at
    }
  end
end
