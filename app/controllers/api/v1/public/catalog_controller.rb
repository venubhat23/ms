class Api::V1::Public::CatalogController < Api::V1::Public::BaseController
  # GET /api/v1/public/brand
  def brand
    render json: { success: true, data: brand_data.merge(website: request.base_url) }
  end

  # GET /api/v1/public/products?page=1&per_page=100&search=honey&category_id=3
  def index
    page = params[:page].to_i.clamp(1, 100_000)
    per_page = params[:per_page].present? ? params[:per_page].to_i.clamp(1, 200) : 100

    scope = Product.active
    scope = scope.where(category_id: params[:category_id].to_i) if params[:category_id].present?
    if (search = text_param(params[:search])).present?
      scope = scope.where('products.name ILIKE ?', "%#{ActiveRecord::Base.sanitize_sql_like(search)}%")
    end

    products = with_listing_data(scope).order(Arel.sql('products.display_order ASC NULLS LAST, products.name ASC, products.id ASC'))
                                       .limit(per_page).offset((page - 1) * per_page).to_a
    # A short first page is the whole list, no COUNT needed.
    total = page == 1 && products.size < per_page ? products.size : scope.count

    render json: {
      success: true,
      brand: brand_data,
      data: products.map { |product| product_data(product) },
      pagination: { page: page, per_page: per_page, total: total, total_pages: (total / per_page.to_f).ceil }
    }
  end

  # GET /api/v1/public/products/:id
  def show
    product = with_listing_data(Product.active.where(id: params[:id])).first
    raise ApiError.new('product_not_found', 'Product not found.', status: :not_found) unless product

    render json: { success: true, data: product_data(product) }
  end

  # GET /api/v1/public/delivery/:pincode
  def delivery
    charge = DeliveryCharge.for_pincode(params[:pincode].to_s)
    data = { pincode: params[:pincode].to_s, deliverable: charge.present? }
    if charge
      data[:area] = charge.area
      data[:delivery_charge] = charge.charge_amount.to_f
      data[:free_delivery_above] = charge.free_delivery_allowed? ? charge.min_order_for_free_delivery.to_f : nil
    end
    render json: { success: true, data: data }
  end

  private

  def with_listing_data(scope)
    stock = StockBatch.where(status: 'active').where('quantity_remaining > 0')
                      .select('product_id, SUM(quantity_remaining) AS total_stock').group(:product_id)
    scope.select('products.*, COALESCE(sq.total_stock, 0) AS cached_stock')
         .joins("LEFT JOIN (#{stock.to_sql}) sq ON sq.product_id = products.id")
         .eager_load(:category, image_attachment: :blob)
         .preload(:product_variants, additional_images_attachments: :blob)
  end

  def product_data(product)
    variants = product.has_multiple_quantities? ? product.sorted_variants : []
    images = product.gallery_urls.map { |url| absolute_url(url) }
    options = variants.map { |variant| variant_data(variant) }
    main = options.first || price_data(product.selling_price, product.original_price.presence || product.price,
                                       product.cached_total_batch_stock, product.gst_enabled? ? product.gst_percentage : 0)

    {
      id: product.id,
      name: product.name,
      description: product.description,
      brand: brand_data,
      category: { id: product.category_id, name: product.category&.name },
      sku: product.sku,
      unit: product.unit_type,
      hsn_code: product.hsn_code,
      image: images.first,
      images: images,
      currency: 'INR',
      **main.slice(:price, :mrp, :discount_percentage, :gst_percentage),
      available_stock: options.any? ? options.sum { |o| o[:available_stock] } : main[:available_stock],
      in_stock: options.any? ? options.any? { |o| o[:in_stock] } : main[:in_stock],
      has_variants: options.any?,
      variants: options,
      updated_at: product.updated_at
    }
  end

  def variant_data(variant)
    { id: variant.id, label: variant.label, weight: variant.weight.to_f, unit: variant.unit, is_default: variant.is_default? }
      .merge(price_data(variant.effective_price, variant.selling_price, variant.available_stock, variant.effective_gst_percentage))
  end

  # price is what the customer pays, GST included.
  def price_data(price, mrp, stock, gst)
    price = price.to_f
    mrp = [mrp.to_f, price].max
    stock = [stock.to_f.floor, 0].max
    {
      price: price,
      mrp: mrp,
      discount_percentage: mrp.positive? ? ((mrp - price) * 100 / mrp).round : 0,
      gst_percentage: gst.to_f,
      available_stock: stock,
      in_stock: stock.positive?
    }
  end
end
