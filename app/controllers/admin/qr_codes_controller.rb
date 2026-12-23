class Admin::QrCodesController < Admin::ApplicationController
  before_action :authenticate_user!
  before_action { require_sidebar_permission!('qr_codes') }

  # Only what a label shows; descriptions and image lists are large.
  LABEL_COLUMNS = %i[id name sku barcode category_id price discount_price has_multiple_quantities].freeze

  # How many labels can be ticked on the list at once.
  MAX_PICKS = 5

  Label = Struct.new(:key, :product, :pack, :price, :code, :shared, keyword_init: true)

  # GET /admin/qr_codes — every active product (one row per pack size) with its
  # code, to pick the labels to print.
  def index
    @labels = labels_for(Product.active.includes(:category))
    @categories = @labels.filter_map { |l| l.product.category }.uniq.sort_by { |c| c.name.to_s.downcase }
  end

  # GET /admin/qr_codes/print?items=p1,v3 — printable sheet, opened in a new
  # tab. Without items it holds every label.
  def print
    scope = Product.active
    if params[:items].present?
      keys = params[:items].to_s.split(',').to_set
      ids = ->(prefix) { keys.filter_map { |k| k[/\A#{prefix}(\d{1,18})\z/, 1] } }
      scope = scope.where(id: ids.('p')).or(scope.where(id: ProductVariant.where(id: ids.('v')).select(:product_id)))
    end
    @labels = labels_for(scope).select { |l| l.code && (keys.nil? || keys.include?(l.key)) }
    render layout: false
  end

  def lookup
    product = Product.find_by(barcode: params[:barcode].to_s.strip)
    unless product
      render json: { found: false, message: "No product found for barcode: #{params[:barcode]}" }
      return
    end

    gst_rate = (product.gst_enabled? && product.gst_percentage.present?) ? product.gst_percentage.to_f : 0.0

    response = {
      found: true,
      id: product.id,
      name: product.name,
      sku: product.sku,
      barcode: product.barcode,
      unit_type: product.unit_type,
      has_multiple_quantities: product.has_multiple_quantities?,
      gst_enabled: product.gst_enabled?,
      gst_rate: gst_rate
    }

    if product.has_multiple_quantities? && product.product_variants.any?
      default_v = product.default_variant || product.product_variants.ordered.first
      response[:variants] = product.product_variants.default_first.map do |v|
        {
          id: v.id,
          label: v.label,
          price: v.effective_price.to_f,
          stock: v.available_stock.to_i,
          is_default: v.is_default
        }
      end
      response[:default_variant_id] = default_v.id
      response[:price] = default_v.effective_price.to_f
    else
      avail = product.total_batch_stock.to_i
      response[:price] = product.price.to_f
      response[:available_stock] = avail
    end

    render json: response
  end

  private

  # Prices follow Admin::BookingsController#scan_item. A pack without its own
  # code carries the product's code; scanning that one asks which pack it is.
  def labels_for(scope)
    scope.select(*LABEL_COLUMNS).includes(:product_variants).order(:name).flat_map do |product|
      product_code = product.barcode.presence
      variants = product.has_multiple_quantities? ? product.sorted_variants : []

      if variants.any?
        variants.map do |v|
          Label.new(key: "v#{v.id}", product: product, pack: v.label, price: v.effective_price,
                    code: v.barcode.presence || product_code, shared: v.barcode.blank? && product_code.present?)
        end
      else
        [Label.new(key: "p#{product.id}", product: product, price: product.discount_price.presence || product.price,
                   code: product_code)]
      end
    end
  end
end
