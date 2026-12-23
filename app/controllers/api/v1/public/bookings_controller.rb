class Api::V1::Public::BookingsController < Api::V1::Public::BaseController
  MAX_ITEMS = 50
  MAX_QUANTITY = 1000
  STATUS_LABELS = {
    'ordered_and_delivery_pending' => 'Order placed',
    'out_for_delivery' => 'Out for delivery'
  }.freeze

  FIELD_NAMES = {
    partner: :partner_name, order_id: :partner_order_id, notes: :notes,
    name: 'customer.name', phone: 'customer.phone', email: 'customer.email'
  }.freeze

  rate_limit to: 30, within: 1.minute, store: RATE_STORE, name: 'book', only: :create, with: -> { too_many_requests }

  # POST /api/v1/public/bookings
  def create
    input = booking_input
    if (existing = existing_booking(input))
      return render_existing(existing, input)
    end

    booking = nil
    ActiveRecord::Base.transaction do
      booking = build_booking(input)
      unless booking.save
        raise ApiError.new('invalid_booking', booking.errors.full_messages.to_sentence)
      end
    end
    render json: { success: true, message: 'Booking placed.', data: booking_data(load_booking(booking.booking_number)) }, status: :created
  rescue ActiveRecord::RecordNotUnique
    # The same order arrived twice at the same moment; the other one won.
    existing = input && existing_booking(input)
    raise unless existing

    render_existing(existing, input)
  end

  # GET /api/v1/public/bookings/:booking_number
  def show
    booking = load_booking(params[:booking_number].to_s.strip.upcase)
    raise ApiError.new('booking_not_found', 'Booking not found.', status: :not_found) unless booking

    render json: { success: true, data: booking_data(booking) }
  end

  private

  def booking_input
    customer = params[:customer].is_a?(ActionController::Parameters) ? params[:customer] : {}
    address = params[:delivery_address].is_a?(ActionController::Parameters) ? params[:delivery_address] : {}
    input = {
      partner: text_param(params[:partner_name]),
      order_id: text_param(params[:partner_order_id]),
      name: text_param(customer[:name]),
      phone: text_param(customer[:phone]).gsub(/\D/, '').sub(/\A(?:91|0)(?=\d{10}\z)/, ''),
      email: text_param(customer[:email]),
      address: text_param(address[:address]),
      landmark: text_param(address[:landmark]),
      city: text_param(address[:city]),
      state: text_param(address[:state]),
      pincode: text_param(address[:pincode]),
      notes: text_param(params[:notes])
    }

    errors = {}
    errors[:partner_name] = 'is required' if input[:partner].blank?
    errors['customer.name'] = 'is required' if input[:name].blank?
    errors['customer.phone'] = 'must be a 10-digit mobile number' unless input[:phone].match?(/\A[6-9]\d{9}\z/)
    errors['customer.email'] = 'is not valid' if input[:email].present? && !input[:email].match?(URI::MailTo::EMAIL_REGEXP)
    errors['delivery_address.address'] = 'is required' if input[:address].blank?
    errors['delivery_address.city'] = 'is required' if input[:city].blank?
    errors['delivery_address.pincode'] = 'must be 6 digits' unless input[:pincode].match?(/\A\d{6}\z/)
    input.each do |key, value|
      next if value.length <= (%i[address notes].include?(key) ? 1000 : 150)

      errors[FIELD_NAMES[key] || "delivery_address.#{key}"] = 'is too long'
    end
    input[:items] = items_input(errors)
    raise ApiError.new('invalid_request', 'Some details are missing or wrong.', details: errors) if errors.any?

    input
  end

  # => { [product_id, variant_id or nil] => quantity }
  def items_input(errors)
    items = params[:items]
    unless items.is_a?(Array) && items.any?
      errors[:items] = 'must have at least one product'
      return {}
    end
    if items.size > MAX_ITEMS
      errors[:items] = "can have at most #{MAX_ITEMS} products"
      return {}
    end

    items.each_with_index.with_object(Hash.new(0)) do |(item, index), result|
      item = {} unless item.is_a?(ActionController::Parameters)
      product_id = whole_number(item[:product_id])
      variant_id = whole_number(item[:variant_id])
      quantity = whole_number(item[:quantity])
      errors["items[#{index}].product_id"] = 'is required' unless product_id
      errors["items[#{index}].variant_id"] = 'is not valid' if item[:variant_id].present? && !variant_id
      unless quantity&.between?(1, MAX_QUANTITY)
        errors["items[#{index}].quantity"] = "must be a whole number from 1 to #{MAX_QUANTITY}"
      end
      result[[product_id, variant_id]] += quantity.to_i
    end
  end

  def whole_number(value)
    text_param(value).then { |text| text.to_i if text.match?(/\A\d{1,9}\z/) }
  end

  def build_booking(input)
    charge = DeliveryCharge.for_pincode(input[:pincode])
    raise ApiError.new('pincode_not_serviceable', "Delivery is not available for pincode #{input[:pincode]}.") unless charge

    # Same rules as a cash-on-delivery order on our own website. The caller is
    # not verified, so it can never mark an order as paid.
    booking = Booking.new(
      booking_date: Time.current,
      status: 'confirmed',
      payment_method: 'cod',
      payment_status: :unpaid,
      booked_by: Booking::THIRD_PARTY,
      external_partner: input[:partner],
      external_order_id: input[:order_id].presence,
      customer_name: input[:name],
      customer_email: input[:email].presence,
      customer_phone: input[:phone],
      delivery_address: [input[:address], input[:landmark],
                         [input[:city], input[:state], input[:pincode]].compact_blank.join(', ')].compact_blank.join("\n"),
      notes: input[:notes].presence
    )
    # Stock is checked in line_for while the products are locked.
    booking.skip_stock_check = true

    # Locked so two orders cannot both take the last item.
    products = Product.active.where(id: input[:items].keys.map(&:first)).order(:id).lock.index_by(&:id)
    ActiveRecord::Associations::Preloader.new(records: products.values, associations: :product_variants).call

    input[:items].each do |(product_id, variant_id), quantity|
      booking.booking_items.build(line_for(products[product_id], product_id, variant_id, quantity))
    end

    order_amount = booking.booking_items.sum { |item| item.price * item.quantity }
    booking.shipping_charges = charge.effective_charge_for(order_amount)
    booking
  end

  def line_for(product, product_id, variant_id, quantity)
    ids = { product_id: product_id, variant_id: variant_id }.compact
    raise ApiError.new('product_not_found', "Product #{product_id} is not available.", details: ids) unless product

    variants = product.has_multiple_quantities? ? product.sorted_variants : []
    variant = variants.find { |v| v.id == variant_id }
    if variants.any? && variant.nil?
      message = variant_id ? "Variant #{variant_id} does not belong to #{product.name}." : "Choose a variant_id for #{product.name}."
      raise ApiError.new('variant_required', message, details: ids.merge(variant_ids: variants.map(&:id)))
    elsif variants.empty? && variant_id
      raise ApiError.new('variant_not_found', "#{product.name} has no variants.", details: ids)
    end

    stock = [(variant ? variant.available_stock : product.cached_total_batch_stock).to_f.floor, 0].max
    if quantity > stock
      raise ApiError.new('insufficient_stock', "Only #{stock} left of #{[product.name, variant&.label].compact.join(' ')}.",
                         status: :conflict, details: ids.merge(available_stock: stock, requested: quantity))
    end

    { product: product, product_variant: variant, quantity: quantity, price: variant ? variant.effective_price : product.selling_price }
  end

  def existing_booking(input)
    return if input[:order_id].blank?

    third_party_bookings.find_by('LOWER(external_partner) = LOWER(?) AND external_order_id = ?', input[:partner], input[:order_id])
  end

  # A booking number opens the public invoice page, so it is only given back
  # to a caller that also knows the customer's phone number.
  def render_existing(booking, input)
    if booking.customer_phone != input[:phone]
      raise ApiError.new('duplicate_partner_order_id', 'This partner_order_id is already used for another booking.', status: :conflict)
    end

    render json: { success: true, message: 'This order was already booked.', data: booking_data(booking) }
  end

  def third_party_bookings
    Booking.where(booked_by: Booking::THIRD_PARTY).includes(booking_items: [:product, :product_variant])
  end

  def load_booking(booking_number)
    third_party_bookings.find_by(booking_number: booking_number)
  end

  # No name, phone or address: anyone can call this.
  def booking_data(booking)
    {
      booking_number: booking.booking_number,
      partner_name: booking.external_partner,
      partner_order_id: booking.external_order_id,
      brand: brand_data,
      status: booking.status,
      status_label: STATUS_LABELS[booking.status] || booking.status.to_s.humanize,
      payment_status: booking.payment_status,
      payment_method: 'cod',
      items: booking.booking_items.map do |item|
        {
          product_id: item.product_id,
          variant_id: item.product_variant_id,
          name: item.product&.name,
          variant: item.product_variant&.label,
          quantity: item.quantity.to_f,
          price: item.price.to_f,
          total: item.total.to_f
        }
      end,
      currency: 'INR',
      items_total: booking.booking_items.sum { |item| item.total.to_f },
      gst_included: booking.tax_amount.to_f,
      discount: booking.discount_amount.to_f,
      delivery_charge: booking.shipping_charges.to_f,
      total_amount: booking.total_amount.to_f,
      courier_service: booking.courier_service.presence,
      tracking_number: booking.tracking_number.presence,
      expected_delivery_date: booking.expected_delivery_date,
      booked_at: booking.created_at,
      updated_at: booking.updated_at
    }
  end
end
