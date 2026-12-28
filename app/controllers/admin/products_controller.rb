class Admin::ProductsController < Admin::ApplicationController
  include LocationHelper

  before_action :set_product, only: [:show, :edit, :update, :edit_variants, :update_variants, :barcodes, :update_barcode, :destroy, :toggle_status, :detail, :dependencies,
                                      :manage_images, :upload_main_image, :upload_additional_image, :destroy_gallery_image]
  before_action :authenticate_user!

  # Exact set of columns the index view/its rendered product methods read.
  # products also carries several large text columns (description, meta_title,
  # meta_description, tags, price_history, occasional_description, etc.) that
  # the index page never displays — selecting only what's needed cuts the
  # per-row payload size on the paginated listing query.
  INDEX_PRODUCT_COLUMNS = %i[
    id name sku status price discount_price discount_type discount_value
    discount_amount original_price is_discounted buying_price stock
    unit_type image_url r2_image_url category_id created_at
    has_multiple_quantities barcode
  ].freeze

  # Sortable index columns (header click → ?sort=key&direction=asc|desc),
  # whitelisted so the param never reaches SQL directly. Category sorts via a
  # subquery, not a join: the search scope's bare `name` would turn ambiguous
  # and the stock filters' GROUP BY products.id would reject a joined column.
  SORTABLE_COLUMNS = {
    'name' => 'LOWER(products.name)',
    'category' => '(SELECT LOWER(categories.name) FROM categories WHERE categories.id = products.category_id)',
    'price' => 'products.price',
    'stock' => 'products.stock',
    'status' => 'products.status'
  }.freeze

  def index
    # additional_images is never read on the index view (only in new/edit forms),
    # so it's deliberately excluded here to avoid an unused eager-load round trip.
    # product_variants IS needed here (unlike the excluded columns above) — the
    # bulk-edit modal reads each row's variants straight off the rendered JSON.
    @products = Product.select(*INDEX_PRODUCT_COLUMNS)

    if params[:search].present?
      @products = @products.search(params[:search])
    end

    if params[:category_id].present?
      @products = @products.by_category(params[:category_id])
      @selected_category_name = Category.where(id: params[:category_id]).pick(:name)
    end

    # Set by picking one product in the quick-search dropdown.
    if params[:product_id].present?
      @products = @products.where(id: params[:product_id])
      @selected_product_name = Product.where(id: params[:product_id]).pick(:name)
    end

    if params[:status].present?
      @products = @products.where(status: params[:status])
    end

    if params[:stock_status].present?
      case params[:stock_status]
      when 'in_stock'
        @products = @products.in_stock
      when 'out_of_stock'
        @products = @products.out_of_stock
      end
    end

    @products = if SORTABLE_COLUMNS.key?(params[:sort])
                  direction = params[:direction] == 'asc' ? 'ASC' : 'DESC'
                  @products.order(Arel.sql("#{SORTABLE_COLUMNS[params[:sort]]} #{direction} NULLS LAST, products.id #{direction}"))
                else
                  @products.recent
                end

    if request.format.csv?
      products = Product.where(id: @products.unscope(:select).select(:id)).includes(:category, :product_variants)
                        .order(created_at: :desc).to_a
      return send_data Product.export_csv(products), filename: "products_#{Date.current}.csv", type: 'text/csv'
    end

    @products = @products.page(params[:page]).per(listing_per_page)

    # Kaminari memoizes total_count in this ivar on first access, so pre-seeding
    # it from a short-lived cache avoids a COUNT(*) round trip on every unfiltered
    # load (the "Total Products" stat tolerates a minute or two of staleness).
    if params[:search].blank? && params[:category_id].blank? && params[:product_id].blank? && params[:status].blank? && params[:stock_status].blank?
      @products.instance_variable_set(:@total_count, Rails.cache.fetch('admin_products/total_count', expires_in: 2.minutes) { Product.count })
    end

    # Both run while the product query below is in flight, so the page waits for
    # one database round trip instead of three in a row.
    categories = Category.ordered.select(:id, :name, :display_order, :status).load_async
    variants = ProductVariant.where(product_id: @products.except(:select).select(:id)).order(:id).load_async

    Product.assign_loaded(@products.to_a, categories: categories.to_a, variants: variants.to_a)
    @categories = categories.select(&:status)

    # Uploaded files are only the fallback for products without an image link.
    without_link = @products.select { |p| p.r2_image_url.blank? && p.image_url.blank? }
    ActiveRecord::Associations::Preloader.new(records: without_link, associations: { image_attachment: :blob }).call if without_link.any?
  end

  def show
    @delivery_rules = @product.delivery_rules.includes(:product).load
  end

  def new
    @product = Product.new

    # Set category if provided in params
    if params[:category_id].present?
      category = Category.find_by(id: params[:category_id])
      @product.category_id = category.id if category
    end

    # Pre-fill name if provided (e.g. from a no-results product search)
    @product.name = params[:name] if params[:name].present?

    @product.delivery_rules.build(rule_type: 'everywhere') # Default rule
    @categories = Category.active.ordered
  end

  def create
    # Process delivery rule location data before creating product
    process_params_delivery_rule_data

    @product = Product.new(product_params)
    if @product.save
      # Handle Cloudinary uploads
      handle_cloudinary_uploads if params[:product][:cloudinary_images].present?

      # Handle automatic R2 uploads for regular file uploads
      handle_automatic_r2_uploads

      respond_to do |format|
        format.html { redirect_to admin_product_path(@product), notice: 'Product was successfully created.' }
        format.json do
          render json: {
            success: true,
            product: {
              id: @product.id, name: @product.name, unit_type: @product.unit_type,
              default_selling_price: @product.default_selling_price || 0
            }
          }
        end
      end
    else
      @categories = Category.active.ordered
      respond_to do |format|
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: { success: false, errors: @product.errors.full_messages }, status: :unprocessable_entity }
      end
    end
  end

  def edit
    @categories = Category.active.ordered
    @existing_rule = @product.delivery_rules.first
  end

  def update
    # Handle image removal before updating
    handle_image_removal if params[:remove_images].present?

    # Process delivery rule location data before updating
    process_params_delivery_rule_data

    # Store vendor purchase ID for stock batch linking before updating
    vendor_purchase_id = params[:vendor_purchase_id].presence

    # Variant ids before/after the save, so the success notice can say how
    # many variants the edit added or removed (set_product preloads them).
    variant_ids_before = @product.product_variants.map(&:id)

    if @product.update(product_params)
      # Clean up variants if multi-quantity was disabled
      @product.product_variants.destroy_all unless @product.has_multiple_quantities?
      variant_ids_after = ProductVariant.where(product_id: @product.id).pluck(:id)

      # Handle Cloudinary uploads
      handle_cloudinary_uploads if params[:product][:cloudinary_images].present?

      # Handle automatic R2 uploads for regular file uploads
      handle_automatic_r2_uploads

      # Link stock changes to vendor purchase if provided
      handle_stock_vendor_purchase_linking(vendor_purchase_id) if vendor_purchase_id && @product.saved_change_to_stock?

      # Handle main image reordering after update
      handle_main_image_setting if params[:main_image_id].present?

      redirect_to admin_product_path(@product),
                  notice: product_updated_notice(variant_ids_after - variant_ids_before, variant_ids_before - variant_ids_after)
    else
      @categories = Category.active.ordered
      render :edit, status: :unprocessable_entity
    end
  end

  # "Product was successfully updated. 1 variant added, 1 variant removed."
  def product_updated_notice(added_ids, removed_ids)
    changes = []
    changes << "#{helpers.pluralize(added_ids.size, 'variant')} added" if added_ids.any?
    changes << "#{helpers.pluralize(removed_ids.size, 'variant')} removed" if removed_ids.any?
    ['Product was successfully updated.', (changes.join(', ').upcase_first + '.' if changes.any?)].compact.join(' ')
  end
  private :product_updated_notice

  # GET /admin/products/:id/barcodes — codes shown in the QR / Barcode popup:
  # one row per variant, or a single row for a product without variants.
  def barcodes
    variants = @product.has_multiple_quantities? ? @product.sorted_variants : []
    rows = variants.any? ? variants.map { |v| barcode_row(v) } : [barcode_row]
    render json: { name: @product.name, rows: rows }
  end

  # PATCH /admin/products/:id/update_barcode
  # variant_id (optional), plus barcode=<number> or generate=1
  def update_barcode
    variant = @product.product_variants.find(params[:variant_id]) if params[:variant_id].present?
    code = params[:generate].present? ? ProductBarcodeService.auto_code(@product, variant) : params[:barcode]
    ProductBarcodeService.assign!(product: @product, variant: variant, code: code)
    render json: { row: barcode_row(variant) }
  rescue ProductBarcodeService::Error => e
    render json: { message: e.message }, status: :unprocessable_entity
  end

  # GET /admin/products/:id/edit_variants — variants only, separate from the
  # full product form.
  def edit_variants
    unless @product.has_multiple_quantities?
      redirect_to admin_product_path(@product), alert: 'This product does not use variants.' and return
    end

    @variants = @product.sorted_variants
  end

  # PATCH /admin/products/:id/update_variants
  def update_variants
    rows = variant_rows
    @product.assign_attributes(product_variants_attributes: rows)
    @variants = @product.product_variants.target

    added = @variants.count(&:new_record?)
    removed = @variants.count(&:marked_for_destruction?)
    updated = @variants.count { |variant| variant_edited?(variant) }

    if added.zero? && removed.zero? && updated.zero?
      redirect_to admin_product_path(@product), notice: 'No variant changes to save.' and return
    end

    @variant_errors = variant_row_errors(rows)
    if @variant_errors.empty? && @product.save
      summary = { 'added' => added, 'removed' => removed, 'updated' => updated }
                .select { |_, count| count.positive? }.map { |label, count| "#{count} #{label}" }
      redirect_to admin_product_path(@product), notice: "Variants saved: #{summary.join(', ')}."
    else
      @variant_errors = @product.errors.full_messages if @variant_errors.empty?
      render :edit_variants, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    @variant_errors = ['Two variants cannot have the same weight and unit.']
    render :edit_variants, status: :unprocessable_entity
  rescue ActiveRecord::RecordNotFound
    redirect_to edit_variants_admin_product_path(@product),
                alert: 'A variant was changed by someone else. Check the list and try again.'
  end

  # GET /admin/products/:id/dependencies — what a delete would touch, for the
  # confirmation prompt. Mirrors purge_and_destroy_product! below.
  def dependencies
    p = @product
    variant_ids = p.product_variants.map(&:id)
    batches = StockBatch.where(product_id: p.id).or(StockBatch.where(product_variant_id: variant_ids))

    deleted = {
      'Stock batches'           => batches,
      'Stock movements'         => StockMovement.where(product_id: p.id),
      'Store stock records'     => StoreInventory.where(product_id: p.id).or(StoreInventory.where(product_variant_id: variant_ids)),
      'Vendor purchase lines'   => VendorPurchaseItem.where(product_id: p.id).or(VendorPurchaseItem.where(product_variant_id: variant_ids)),
      'Sale items'              => SaleItem.where(product_id: p.id).or(SaleItem.where(stock_batch_id: batches.select(:id))),
      'Milk delivery tasks'     => MilkDeliveryTask.where(product_id: p.id),
      'Milk subscriptions'      => MilkSubscription.where(product_id: p.id),
      'Booking schedules'       => BookingSchedule.where(product_id: p.id),
      'Subscription templates'  => SubscriptionTemplate.where(product_id: p.id),
      'Customer formats'        => CustomerFormat.where(product_id: p.id),
      'Stock transfers'         => StockTransfer.where(product_id: p.id),
      'Wishlist entries'        => Wishlist.where(product_id: p.id),
      'Delivery rules'          => p.delivery_rules,
      'Reviews'                 => p.product_reviews,
      'Ratings'                 => p.product_ratings
    }
    # History that is kept, only unlinked from the product
    kept = {
      'Booking lines'  => p.booking_items,
      'Order lines'    => p.order_items,
      'Invoice lines'  => InvoiceItem.where(product_id: p.id)
    }

    # Every count as a scalar subquery of one SELECT: one DB round trip, not 19.
    scopes = deleted.merge(kept)
    subqueries = scopes.values.map { |scope| "(#{scope.reorder(nil).select(Arel.sql('COUNT(*)')).to_sql})" }
    counts = scopes.keys.zip(ActiveRecord::Base.connection.select_rows("SELECT #{subqueries.join(', ')}").first.map(&:to_i)).to_h
    deleted = [['Product variants', variant_ids.size]] + deleted.keys.map { |label| [label, counts[label]] }
    kept = kept.keys.map { |label| [label, counts[label]] }
    to_groups = ->(rows) { rows.select { |_, c| c.positive? }.map { |label, count| { label: label, count: count } } }

    render json: { product_name: p.name, deleted: to_groups.(deleted), kept: to_groups.(kept) }
  end

  def destroy
    product_name = @product.name
    purge_and_destroy_product!(@product)
    redirect_to admin_products_path, notice: "Product '#{product_name}' was deleted successfully."
  rescue ActiveRecord::InvalidForeignKey => e
    blocking_table = e.message[/referenced from table "(\w+)"/, 1] || e.message.scan(/table "(\w+)"/).flatten.last || 'related records'
    redirect_to admin_products_path,
      alert: "Could not delete '#{product_name}': it still has #{blocking_table.humanize.downcase} referencing it. Remove or reassign those first, or mark the product inactive instead of deleting it."
  rescue => e
    redirect_to admin_products_path, alert: "Could not delete product: #{e.message}"
  end

  def toggle_status
    new_status = case @product.status
                 when 'active'
                   'inactive'
                 when 'inactive'
                   'active'
                 else
                   'active'
                 end

    if @product.update(status: new_status)
      respond_to do |format|
        format.json { render json: { status: @product.status, message: "Product #{@product.status} successfully" } }
        format.html { redirect_to admin_products_path, notice: "Product #{@product.status} successfully" }
      end
    else
      error = @product.errors.full_messages.to_sentence
      respond_to do |format|
        format.json { render json: { status: @product.status_was, message: "Could not update #{@product.name}: #{error}" }, status: :unprocessable_entity }
        format.html { redirect_to admin_products_path, alert: "Could not update #{@product.name}: #{error}" }
      end
    end
  end

  def detail
    # Comprehensive product detail page with all e-commerce features
    @related_products = Product.where(category_id: @product.category_id).where.not(id: @product.id).limit(4).load_async

    # Real reviews from database. Loading the association once (instead of
    # a separate .recent.limit(10) query) lets average_rating/total_reviews/
    # review_percentage_distribution below reuse it via their loaded? check
    # (see Product model) instead of firing ~5 more queries each.
    @product.approved_reviews.load
    @reviews = @product.approved_reviews.sort_by(&:created_at).reverse.first(10)
    @review_summary = {
      average_rating: @product.average_rating,
      total_reviews: @product.total_reviews,
      distribution: @product.review_percentage_distribution
    }

    # Initialize new review for the form
    @new_review = @product.product_reviews.build

    # Price tracking data for all products
    @all_products_with_prices = Product.active
      .where.not(today_price: nil)
      .select(:id, :name, :price, :today_price, :yesterday_price, :price_change_percentage, :last_price_update, :price_history)
      .limit(10)
      .order(:name)
      .load_async

    # Market overview statistics
    @market_stats = calculate_market_stats

    @specifications = get_product_specifications
    render layout: 'application'
  end

  def bulk_action
    case params[:bulk_action]
    when 'activate'
      Product.where(id: params[:product_ids]).update_all(status: 'active')
      redirect_to admin_products_path, notice: 'Products activated successfully'
    when 'deactivate'
      Product.where(id: params[:product_ids]).update_all(status: 'inactive')
      redirect_to admin_products_path, notice: 'Products deactivated successfully'
    when 'delete'
      products = Product.where(id: params[:product_ids]).to_a
      errors = []
      deleted = 0
      products.each do |product|
        purge_and_destroy_product!(product)
        deleted += 1
      rescue => e
        errors << "#{product.name}: #{e.message}"
      end

      if errors.empty?
        redirect_to admin_products_path, notice: "#{deleted} product(s) deleted successfully"
      else
        redirect_to admin_products_path, alert: "Deleted #{deleted}. Could not delete: #{errors.join(' | ')}"
      end
    else
      redirect_to admin_products_path, alert: 'Invalid action'
    end
  end

  # POST /admin/products/bulk_update
  #
  # Row-level edits from the index page's "Bulk Edit" modal. Products with
  # variants keep price/stock disabled client-side (they're variant-driven),
  # so only their name/status/category ever arrive here for those rows.
  # Stock reconciliation on a plain product is handled entirely by
  # Product#update_stock_batch (an after_update callback) — no manual batch
  # bookkeeping needed here, unlike variant stock which IS the source of
  # truth for a multi-quantity product and just gets written directly.
  def bulk_update
    product_updates = params[:products] || {}
    variant_updates  = params[:variants] || {}
    updated = 0
    errors  = []

    products_by_id = Product.where(id: product_updates.keys).index_by(&:id)
    product_updates.each do |id, attrs|
      product = products_by_id[id.to_i]
      next unless product

      permitted = attrs.permit(:name, :price, :buying_price, :stock, :unit_type, :status, :category_id)
      permitted = permitted.except(:price, :stock) if product.has_multiple_quantities?

      if product.update(permitted)
        updated += 1
      else
        errors << "#{product.name}: #{product.errors.full_messages.join(', ')}"
      end
    end

    variants_by_id = ProductVariant.where(id: variant_updates.keys).includes(:product).index_by(&:id)
    variant_updates.each do |vid, attrs|
      variant = variants_by_id[vid.to_i]
      next unless variant

      permitted = attrs.permit(:selling_price, :buying_price, :available_stock)

      if variant.update(permitted)
        updated += 1
      else
        errors << "#{variant.product&.name} #{variant.label}: #{variant.errors.full_messages.join(', ')}"
      end
    end

    if errors.empty?
      redirect_to admin_products_path, notice: "#{updated} row(s) updated successfully"
    else
      redirect_to admin_products_path, alert: "Updated #{updated}. Issues: #{errors.join(' | ')}"
    end
  rescue => e
    redirect_to admin_products_path, alert: "Bulk update failed: #{e.message}"
  end

  def products_chart
    # Get all products with price tracking
    @products_with_prices = Product.active
      .where.not(today_price: nil)
      .includes(:category)
      .order(:name)

    # Calculate market statistics
    @market_stats = calculate_market_stats

    render layout: 'application'
  end

  # Cloudinary upload action - MUST be public
  def upload_cloudinary_image
    respond_to do |format|
      if params[:image].present?
        begin
          Rails.logger.info "🔄 Starting Cloudinary upload for file: #{params[:image].original_filename}"
          Rails.logger.info "📁 File size: #{params[:image].size} bytes"
          Rails.logger.info "🎯 Content type: #{params[:image].content_type}"

          # Upload to Cloudinary
          result = Cloudinary::Uploader.upload(
            params[:image].tempfile,
            folder: 'products',
            public_id: "product-temp-#{SecureRandom.hex(8)}",
            overwrite: true,
            resource_type: :auto,
            transformation: [
              { width: 1200, height: 1200, crop: :limit, quality: :auto, fetch_format: :auto }
            ]
          )

          Rails.logger.info "✅ Cloudinary upload successful: #{result['public_id']}"

          format.json {
            render json: {
              success: true,
              public_id: result['public_id'],
              url: result['secure_url'],
              thumbnail_url: Cloudinary::Utils.cloudinary_url(result['public_id'], width: 300, height: 300, crop: :fill)
            }
          }
        rescue => e
          Rails.logger.error "❌ Cloudinary upload failed: #{e.message}"
          Rails.logger.error "📋 Error class: #{e.class.name}"
          Rails.logger.error "🔍 Backtrace: #{e.backtrace.first(3).join(' | ')}"

          format.json {
            render json: {
              success: false,
              error: "Upload failed: #{e.message}",
              error_class: e.class.name
            }, status: :unprocessable_entity
          }
        end
      else
        Rails.logger.warn "⚠️ No image provided in upload request"
        format.json {
          render json: {
            success: false,
            error: "No image provided"
          }, status: :bad_request
        }
      end
    end
  end

  def upload_r2_image
    respond_to do |format|
      if params[:image].present?
        begin
          Rails.logger.info "🔄 Starting R2 upload for file: #{params[:image].original_filename}"
          Rails.logger.info "📁 File size: #{params[:image].size} bytes"
          Rails.logger.info "🎯 Content type: #{params[:image].content_type}"

          # Upload to R2
          result = R2Service.upload(params[:image], folder: 'products')

          if result[:error]
            Rails.logger.error "❌ R2 upload failed: #{result[:error]}"
            format.json { render json: { error: result[:error] }, status: :unprocessable_entity }
          else
            Rails.logger.info "✅ R2 upload successful: #{result[:key]}"
            format.json { render json: {
              key: result[:key],
              filename: result[:filename],
              public_url: result[:public_url],
              size: result[:size]
            }}
          end

        rescue => e
          Rails.logger.error "💥 R2 upload exception: #{e.message}"
          Rails.logger.error e.backtrace.join("\n")
          format.json { render json: { error: "Upload failed: #{e.message}" }, status: :internal_server_error }
        end
      else
        Rails.logger.warn "⚠️ No image provided in R2 upload request"
        format.json { render json: { error: "No image provided" }, status: :bad_request }
      end
    end
  end

  def delete_r2_image
    respond_to do |format|
      image_url = params[:image_url]
      delete_from_storage = params[:permanent] == 'true'

      if image_url.blank?
        format.json { render json: { error: "Image URL is required" }, status: :bad_request }
        return
      end

      begin
        Rails.logger.info "🗑️ Starting R2 image deletion for URL: #{image_url}"
        Rails.logger.info "🔥 Permanent deletion: #{delete_from_storage}"

        # Extract key from URL for R2 deletion
        if delete_from_storage
          # Extract the key from the public URL
          # URL format: https://pub-xxx.r2.dev/products/20240318_123456_filename.jpg
          key = extract_r2_key_from_url(image_url)

          if key
            Rails.logger.info "🔑 Extracted key: #{key}"
            success = R2Service.delete(key)

            if success
              Rails.logger.info "✅ R2 image permanently deleted: #{key}"
              format.json { render json: {
                success: true,
                message: "Image permanently deleted from R2 storage",
                deleted_from_storage: true
              }}
            else
              Rails.logger.error "❌ Failed to delete from R2 storage: #{key}"
              format.json { render json: {
                success: true,
                message: "Image unlinked from product (R2 deletion failed)",
                deleted_from_storage: false
              }}
            end
          else
            Rails.logger.warn "⚠️ Could not extract key from URL: #{image_url}"
            format.json { render json: {
              success: true,
              message: "Image unlinked from product (could not delete from storage)",
              deleted_from_storage: false
            }}
          end
        else
          Rails.logger.info "🔗 Only unlinking image from product"
          format.json { render json: {
            success: true,
            message: "Image unlinked from product",
            deleted_from_storage: false
          }}
        end

      rescue => e
        Rails.logger.error "💥 R2 image deletion exception: #{e.message}"
        Rails.logger.error e.backtrace.join("\n")
        format.json { render json: { error: "Deletion failed: #{e.message}" }, status: :internal_server_error }
      end
    end
  end

  # Dedicated page for viewing/editing/deleting a single product's images
  def manage_images
    @variants = @product.product_variants.ordered
    @gallery = @product.image_gallery
  end

  def upload_main_image
    if params[:image].blank?
      redirect_to manage_images_admin_product_path(@product), alert: 'Please choose an image to upload.' and return
    end

    result = R2Service.upload(params[:image], folder: 'products')

    if result[:error]
      redirect_to manage_images_admin_product_path(@product), alert: "Upload failed: #{result[:error]}"
    else
      old_url = @product.r2_image_url
      @product.update!(r2_image_url: result[:public_url])

      if old_url.present?
        old_key = extract_r2_key_from_url(old_url)
        R2Service.delete(old_key) if old_key
      end

      redirect_to manage_images_admin_product_path(@product), notice: 'Main image updated successfully.'
    end
  end

  def upload_additional_image
    if params[:image].blank?
      redirect_to manage_images_admin_product_path(@product), alert: 'Please choose an image to upload.' and return
    end

    result = R2Service.upload(params[:image], folder: 'products')

    if result[:error]
      redirect_to manage_images_admin_product_path(@product), alert: "Upload failed: #{result[:error]}"
    else
      @product.add_additional_r2_image(result[:public_url])
      @product.save!
      redirect_to manage_images_admin_product_path(@product), notice: 'Image added successfully.'
    end
  end

  def destroy_gallery_image
    removed_url = @product.remove_gallery_image!(params[:gallery_id])

    if removed_url.present?
      removed_key = extract_r2_key_from_url(removed_url)
      R2Service.delete(removed_key) if removed_key
    end

    redirect_to manage_images_admin_product_path(@product), notice: 'Image removed successfully.'
  end

  # Select2 AJAX source for the "Product Catalog" quick-search dropdown.
  def search
    products = Product.select(:id, :name, :sku, :status, :price, :stock, :unit_type, :image_url, :r2_image_url, :category_id)
                      .includes(:category, image_attachment: :blob)
                      .search(params[:q])
                      .order(Arel.sql("CASE WHEN name ILIKE #{Product.connection.quote("#{Product.sanitize_sql_like(params[:q].to_s.strip)}%")} THEN 0 ELSE 1 END, name ASC"))
                      .limit(20)
    products = products.by_category(params[:category_id]) if params[:category_id].present?

    render json: {
      results: products.map { |p|
        {
          id: p.id,
          text: p.name,
          sku: p.sku,
          status: p.status,
          price: p.price.to_f,
          stock: p.stock.to_i,
          unit: p.unit_type,
          category: p.category&.name,
          image: p.main_image_url(width: 80, height: 80),
          url: admin_product_path(p)
        }
      }
    }
  end

  # Select2 source for the catalog's category filter. Lives here rather than on
  # CategoriesController so it needs no more access than the products page does.
  # Inactive categories are included because their products are still listed.
  def categories_for_select
    categories = Category.select(:id, :name, :status).ordered.limit(30)
    if params[:q].present?
      categories = categories.where('name ILIKE ?', "%#{Category.sanitize_sql_like(params[:q].to_s.strip)}%")
    end
    categories = categories.to_a
    counts = Product.where(category_id: categories.map(&:id)).group(:category_id).count

    render json: {
      results: categories.map { |c|
        { id: c.id, text: c.name, active: c.status, count: counts.fetch(c.id, 0) }
      }
    }
  end

  private

  def extract_r2_key_from_url(image_url)
    # Extract key from R2 public URL
    # URL format: https://pub-63bb824effac95b1f3b291eb9385d33c.r2.dev/products/20240318_123456_filename.jpg
    # Key format: products/20240318_123456_filename.jpg

    begin
      uri = URI.parse(image_url)
      # Remove leading slash and return the path as key
      key = uri.path[1..-1] if uri.path
      Rails.logger.info "🔍 Extracted key from URL: #{image_url} -> #{key}"
      key
    rescue => e
      Rails.logger.error "❌ Failed to parse URL: #{image_url} - #{e.message}"
      nil
    end
  end

  def handle_stock_vendor_purchase_linking(vendor_purchase_id)
    return unless vendor_purchase_id

    begin
      vendor_purchase = VendorPurchase.find(vendor_purchase_id)

      # Find the most recent stock batch for this product
      latest_batch = @product.stock_batches.by_fifo.last

      # Update the stock batch to link to the vendor purchase
      if latest_batch && latest_batch.vendor_purchase_id.nil?
        latest_batch.update!(
          vendor_purchase: vendor_purchase,
          vendor: vendor_purchase.vendor
        )

        Rails.logger.info "Linked stock batch #{latest_batch.id} to vendor purchase #{vendor_purchase.purchase_number}"
      end
    rescue ActiveRecord::RecordNotFound
      Rails.logger.warn "Vendor purchase #{vendor_purchase_id} not found for stock linking"
    rescue => e
      Rails.logger.error "Failed to link stock to vendor purchase: #{e.message}"
    end
  end

  def process_params_delivery_rule_data
    return unless params[:product] && params[:product][:delivery_rules_attributes]

    params[:product][:delivery_rules_attributes].each do |index, rule_attrs|
      next unless rule_attrs

      rule_type = rule_attrs[:rule_type]

      # Handle legacy 'all' rule type for backward compatibility
      if rule_type == 'all'
        rule_attrs[:rule_type] = 'everywhere'
        rule_type = 'everywhere'
      end

      case rule_type
      when 'state'
        if rule_attrs[:location_data_states].present?
          location_data = rule_attrs[:location_data_states].reject(&:blank?)
          rule_attrs[:location_data] = location_data.to_json
        end
      when 'city'
        if rule_attrs[:location_data_cities].present?
          location_data = rule_attrs[:location_data_cities].reject(&:blank?)
          rule_attrs[:location_data] = location_data.to_json
        end
      when 'pincode'
        if rule_attrs[:location_data_pincodes].present?
          pincodes = rule_attrs[:location_data_pincodes].split(',').map(&:strip).reject(&:blank?)
          rule_attrs[:location_data] = pincodes.to_json
        end
      when 'everywhere'
        rule_attrs[:location_data] = '[]'
      end

      # Clean up the temporary parameters BEFORE they get to the model
      rule_attrs.delete(:location_data_states)
      rule_attrs.delete(:location_data_cities)
      rule_attrs.delete(:location_data_pincodes)
    end
  end

  def barcode_row(variant = nil)
    code = (variant || @product).barcode
    {
      variant_id: variant&.id,
      label: variant ? variant.label : 'Single pack',
      price: (variant ? variant.effective_price : (@product.discount_price.presence || @product.price)).to_f,
      barcode: code,
      qr_svg: (RQRCode::QRCode.new(code).as_svg(viewbox: true, use_path: true, module_size: 4) if code.present?)
    }
  end

  def set_product
    scope = Product.preload(:product_variants)
    scope = scope.eager_load(:category) if action_name == 'show'
    @product = scope.find(params[:id])
  end

  # Shared by #destroy and the bulk "Delete Selected" action so both paths
  # clean up the same dependent records instead of hitting a bare FK error.
  def purge_and_destroy_product!(product)
    ActiveRecord::Base.transaction do
      # Preserve historical booking/order records — clear product reference instead of deleting
      product.booking_items.update_all(product_id: nil)
      product.order_items.update_all(product_id: nil) if product.respond_to?(:order_items)
      InvoiceItem.where(product_id: product.id).update_all(product_id: nil)

      # Milk delivery tasks/schedules require product_id, so they can't be nullified —
      # unlink the historical records that point at them, then remove them with the product.
      task_ids = MilkDeliveryTask.where(product_id: product.id).pluck(:id)
      InvoiceItem.where(milk_delivery_task_id: task_ids).update_all(milk_delivery_task_id: nil) if task_ids.any?
      MilkDeliveryTask.where(id: task_ids).delete_all
      MilkSubscription.where(product_id: product.id).delete_all

      schedule_ids = BookingSchedule.where(product_id: product.id).pluck(:id)
      Booking.where(booking_schedule_id: schedule_ids).update_all(booking_schedule_id: nil) if schedule_ids.any?
      BookingSchedule.where(id: schedule_ids).delete_all

      # These only ever make sense in the context of this product — remove them with it.
      Wishlist.where(product_id: product.id).delete_all
      SubscriptionTemplate.where(product_id: product.id).delete_all
      CustomerFormat.where(product_id: product.id).delete_all
      StockTransfer.where(product_id: product.id).delete_all

      # Stock records, deleted children-first. Left to product.destroy! these
      # failed: variants are destroyed before the stock batches / purchase lines
      # that reference them, batches before their sale items (restrict_with_error),
      # and store_inventories was never cleared — any one blocked the delete.
      variant_ids = product.product_variants.pluck(:id)
      batch_ids = StockBatch.where(product_id: product.id)
                            .or(StockBatch.where(product_variant_id: variant_ids)).pluck(:id)
      SaleItem.where(product_id: product.id).or(SaleItem.where(stock_batch_id: batch_ids)).delete_all
      StockBatch.where(id: batch_ids).delete_all
      VendorPurchaseItem.where(product_id: product.id)
                        .or(VendorPurchaseItem.where(product_variant_id: variant_ids)).delete_all
      StoreInventory.where(product_id: product.id)
                    .or(StoreInventory.where(product_variant_id: variant_ids)).delete_all
      StockMovement.where(product_id: product.id).delete_all
      if variant_ids.any?
        BookingItem.where(product_variant_id: variant_ids).update_all(product_variant_id: nil)
        OrderItem.where(product_variant_id: variant_ids).update_all(product_variant_id: nil)
      end

      product.destroy!
    end
  end

  def calculate_market_stats
    products_with_prices = Product.active.where.not(today_price: nil, yesterday_price: nil)

    # Gainer/loser need their own ORDER BY queries, so they run in the
    # background while the aggregate below does.
    gainer = products_with_prices.order(price_change_percentage: :desc).limit(1).load_async
    loser = products_with_prices.order(price_change_percentage: :asc).limit(1).load_async

    # total/increases/decreases/stable/avg used to be 5 separate round trips
    # (plus a 6th .empty? check) — one conditional-aggregation query instead,
    # same pattern used for admin/coupons#index stats.
    row = products_with_prices.select(
      "COUNT(*) AS total_count, " \
      "COUNT(CASE WHEN price_change_percentage > 0 THEN 1 END) AS increases_count, " \
      "COUNT(CASE WHEN price_change_percentage < 0 THEN 1 END) AS decreases_count, " \
      "COUNT(CASE WHEN price_change_percentage = 0 THEN 1 END) AS stable_count, " \
      "AVG(price_change_percentage) AS avg_change"
    ).take

    total_products = row.total_count.to_i
    return {} if total_products.zero?

    avg_change = row.avg_change ? row.avg_change.to_f.round(2) : 0

    biggest_gainer = gainer.first
    biggest_loser = loser.first

    {
      total_products: total_products,
      price_increases: row.increases_count.to_i,
      price_decreases: row.decreases_count.to_i,
      price_stable: row.stable_count.to_i,
      avg_change: avg_change,
      biggest_gainer: biggest_gainer,
      biggest_loser: biggest_loser,
      market_trend: avg_change > 0 ? 'bullish' : (avg_change < 0 ? 'bearish' : 'stable')
    }
  end

  def handle_image_removal
    return unless params[:remove_images].present?

    image_ids_to_remove = params[:remove_images].map(&:to_i)

    # Handle main image removal
    if @product.image.attached? && image_ids_to_remove.include?(@product.image.id)
      Rails.logger.info "Removing main image: #{@product.image.filename}"
      @product.image.purge
    end

    # Handle additional images removal
    images_to_remove = @product.additional_images.where(id: image_ids_to_remove)
    images_to_remove.each do |image|
      Rails.logger.info "Removing additional image: #{image.filename}"
      image.purge
    end

    Rails.logger.info "Removed #{images_to_remove.count} additional images from product #{@product.id}"
  end

  def handle_main_image_setting
    return unless params[:main_image_id].present?

    main_image_id = params[:main_image_id].to_i

    # Check if it's currently an additional image
    main_image = @product.additional_images.find_by(id: main_image_id)
    return unless main_image

    # Move the selected image from additional_images to main image
    current_main = @product.image if @product.image.attached?

    # Detach from additional images
    @product.additional_images.detach(main_image.blob)

    # If there was a main image, move it to additional images
    if current_main
      @product.additional_images.attach(current_main.blob)
      @product.image.detach
    end

    # Set as main image
    @product.image.attach(main_image.blob)

    Rails.logger.info "Set image #{main_image_id} as main image for product #{@product.id}"
  end

  def get_product_specifications
    if @product.name.downcase.include?('iphone')
      {
        'Display' => '6.7-inch Super Retina XDR display with ProMotion technology',
        'Chip' => 'A17 Pro chip with 6-core GPU',
        'Camera System' => '48MP Main | 12MP Ultra Wide | 12MP Telephoto with 5x optical zoom',
        'Video' => '4K Dolby Vision recording up to 60 fps',
        'Battery' => 'Up to 29 hours video playback',
        'Storage Options' => '256GB, 512GB, 1TB',
        'Operating System' => 'iOS 17',
        'Connectivity' => '5G, Wi-Fi 6E, Bluetooth 5.3',
        'Materials' => 'Titanium design with textured matte glass back',
        'Water Resistance' => 'IP68 (maximum depth of 6 meters up to 30 minutes)',
        'Face ID' => 'Enabled by TrueDepth camera for secure authentication',
        'Action Button' => 'Customizable Action Button for quick shortcuts'
      }
    else
      {
        'Brand' => @product.category&.name || 'Premium Brand',
        'Model' => @product.name,
        'Weight' => @product.weight || 'Not specified',
        'Dimensions' => @product.dimensions || 'Not specified',
        'Warranty' => '1 Year Manufacturer Warranty',
        'In the Box' => 'Product, User Manual, Warranty Card',
        'Country of Origin' => 'Made in India',
        'Material' => 'Premium Quality Materials'
      }
    end
  end

  def process_delivery_rule_location_data
    return unless params[:product] && params[:product][:delivery_rules_attributes]

    params[:product][:delivery_rules_attributes].each do |index, rule_attrs|
      next unless rule_attrs

      rule_type = rule_attrs[:rule_type]

      # Handle legacy 'all' rule type for backward compatibility
      if rule_type == 'all'
        rule_attrs[:rule_type] = 'everywhere'
        rule_type = 'everywhere'
      end

      case rule_type
      when 'state'
        if rule_attrs[:location_data_states].present?
          location_data = rule_attrs[:location_data_states].reject(&:blank?)
          rule_attrs[:location_data] = location_data.to_json
        end
      when 'city'
        if rule_attrs[:location_data_cities].present?
          location_data = rule_attrs[:location_data_cities].reject(&:blank?)
          rule_attrs[:location_data] = location_data.to_json
        end
      when 'pincode'
        if rule_attrs[:location_data_pincodes].present?
          pincodes = rule_attrs[:location_data_pincodes].split(',').map(&:strip).reject(&:blank?)
          rule_attrs[:location_data] = pincodes.to_json
        end
      when 'everywhere'
        rule_attrs[:location_data] = '[]'
      end

      # Clean up the temporary parameters
      rule_attrs.delete(:location_data_states)
      rule_attrs.delete(:location_data_cities)
      rule_attrs.delete(:location_data_pincodes)
    end
  end

  def product_params
    params.require(:product).permit(
      :name, :description, :category_id, :price, :discount_price, :stock, :initial_stock,
      :status, :sku, :hsn_code, :weight, :dimensions, :meta_title, :meta_description, :tags,
      :buying_price, :b2b_price, :discount_type, :discount_value, :original_price, :discount_amount, :is_discounted,
      :product_type, :unit_type, :is_subscription_enabled,
      :is_occasional_product, :occasional_start_date, :occasional_end_date, :occasional_description, :occasional_auto_hide,
      :occasional_schedule_type, :occasional_recurring_from_day, :occasional_recurring_from_time,
      :occasional_recurring_to_day, :occasional_recurring_to_time,
      :image_url, :additional_images_urls, :r2_image_url, :r2_additional_images,
      # GST Configuration Parameters
      :gst_enabled, :gst_percentage, :cgst_percentage, :sgst_percentage, :igst_percentage,
      :gst_amount, :cgst_amount, :sgst_amount, :igst_amount, :final_amount_with_gst, :base_price_excluding_gst,
      :has_multiple_quantities,
      :image,
      additional_images: [],
      remove_images: [],
      cloudinary_images: [],
      product_variants_attributes: [
        :id, :weight, :unit, :buying_price, :selling_price, :b2b_selling_price,
        :discount_enabled, :discount_type, :discount_value, :discount_amount,
        :available_stock, :is_default, :display_order,
        :gst_percentage, :gst_amount, :final_price_with_gst, :_destroy
      ],
      delivery_rules_attributes: [
        :id, :rule_type, :location_data, :is_excluded, :delivery_days, :delivery_charge, :_destroy,
        :location_data_pincodes, { location_data_states: [] }, { location_data_cities: [] }
      ]
    )
  end

  private

  def variant_rows
    rows = params.fetch(:product, {}).permit(product_variants_attributes: [
      :id, :weight, :unit, :buying_price, :selling_price, :b2b_selling_price,
      :discount_enabled, :discount_type, :discount_value,
      :available_stock, :stock_loaded, :gst_percentage, :_destroy
    ]).to_h.fetch('product_variants_attributes', {})

    kept_keys = rows.reject { |_, row| row['_destroy'] == '1' }.keys
    default_key = kept_keys.include?(params[:default_variant]) ? params[:default_variant] : kept_keys.first

    rows.each do |key, row|
      row['is_default'] = key == default_key
      row['discount_type'] = row['discount_type'].presence
      # Bookings lower variant stock while this page sits open, so a box the
      # admin left alone must not write its old number back over those sales.
      row.delete('available_stock') if row['id'].present? && row['available_stock'] == row['stock_loaded']
      row.delete('stock_loaded')
    end
  end

  # Losing the default flag only follows from another row taking it, so that
  # row isn't an edit of its own.
  def variant_edited?(variant)
    return false if variant.new_record? || variant.marked_for_destruction?

    (variant.changed - (variant.is_default? ? [] : ['is_default'])).any?
  end

  # accepts_nested_attributes_for silently drops rows with no weight or price,
  # and the database rejects a repeated weight + unit with an exception.
  def variant_row_errors(rows)
    errors = []
    if rows.values.any? { |row| row['_destroy'] != '1' && (row['weight'].blank? || row['selling_price'].blank?) }
      errors << 'Every variant needs a weight and a selling price.'
    end

    @variants.reject(&:marked_for_destruction?).group_by { |v| [v.weight&.to_d, v.unit] }.each do |(weight, unit), same|
      errors << "Only one #{weight.to_f.to_s.sub(/\.0$/, '')} #{unit} variant is allowed." if weight && same.size > 1
    end
    errors
  end

  def handle_cloudinary_uploads
    return unless params[:product][:cloudinary_images].is_a?(Array)

    uploaded_images = []

    params[:product][:cloudinary_images].each_with_index do |image_file, index|
      next unless image_file.respond_to?(:tempfile) || image_file.respond_to?(:read)

      begin
        result = Cloudinary::Uploader.upload(
          image_file.tempfile || image_file,
          folder: 'products',
          public_id: "product-#{@product.id}-#{index}-#{SecureRandom.hex(4)}",
          overwrite: true,
          resource_type: :auto,
          transformation: [
            { width: 1200, height: 1200, crop: :limit, quality: :auto, fetch_format: :auto }
          ]
        )

        uploaded_images << result['public_id']

        # Set first image as main image
        if index == 0 && @product.image_url.blank?
          @product.update_column(:image_url, result['public_id'])
        end
      rescue => e
        Rails.logger.error "Cloudinary upload failed: #{e.message}"
      end
    end

    # Add additional images to existing array
    if uploaded_images.any?
      if uploaded_images.length > 1
        additional_images = uploaded_images[1..-1] # Skip first image (main)
        current_additional = @product.additional_cloudinary_images
        @product.update_column(:additional_images_urls, (current_additional + additional_images).to_json)
      end
    end
  end

  def handle_automatic_r2_uploads
    uploaded_r2_images = []

    # Handle main image upload to R2
    if @product.image.attached?
      begin
        Rails.logger.info "🔄 Uploading main image to R2: #{@product.image.filename}"

        # Convert the Active Storage attachment to a format R2Service can handle
        temp_file = create_temp_file_from_attachment(@product.image)

        result = R2Service.upload(temp_file, folder: 'products')

        if result[:error]
          Rails.logger.error "❌ R2 main image upload failed: #{result[:error]}"
        else
          Rails.logger.info "✅ R2 main image upload successful: #{result[:key]}"
          @product.update_column(:r2_image_url, result[:public_url])
          uploaded_r2_images << result
        end

        # Clean up temp file
        temp_file.unlink if temp_file && File.exist?(temp_file.path)
      rescue => e
        Rails.logger.error "💥 R2 main image upload exception: #{e.message}"
        Rails.logger.error e.backtrace.join("\n")
      end
    end

    # Handle additional images upload to R2
    if @product.additional_images.attached?
      additional_r2_urls = []

      @product.additional_images.each_with_index do |additional_image, index|
        begin
          Rails.logger.info "🔄 Uploading additional image #{index + 1} to R2: #{additional_image.filename}"

          # Convert the Active Storage attachment to a format R2Service can handle
          temp_file = create_temp_file_from_attachment(additional_image)

          result = R2Service.upload(temp_file, folder: 'products')

          if result[:error]
            Rails.logger.error "❌ R2 additional image #{index + 1} upload failed: #{result[:error]}"
          else
            Rails.logger.info "✅ R2 additional image #{index + 1} upload successful: #{result[:key]}"
            additional_r2_urls << result[:public_url]
            uploaded_r2_images << result
          end

          # Clean up temp file
          temp_file.unlink if temp_file && File.exist?(temp_file.path)
        rescue => e
          Rails.logger.error "💥 R2 additional image #{index + 1} upload exception: #{e.message}"
          Rails.logger.error e.backtrace.join("\n")
        end
      end

      # Update additional R2 images if any were uploaded
      if additional_r2_urls.any?
        # Parse existing additional images or create empty array
        existing_additional = begin
          JSON.parse(@product.r2_additional_images || '[]')
        rescue JSON::ParserError
          []
        end

        # Merge with new uploads
        combined_additional = (existing_additional + additional_r2_urls).uniq
        @product.update_column(:r2_additional_images, combined_additional.to_json)
      end
    end

    if uploaded_r2_images.any?
      Rails.logger.info "✅ Successfully uploaded #{uploaded_r2_images.count} image(s) to R2 for product #{@product.id}"
    else
      Rails.logger.info "ℹ️ No new images to upload to R2 for product #{@product.id}"
    end

    uploaded_r2_images
  end

  def create_temp_file_from_attachment(attachment)
    # Create a temporary file that mimics the uploaded file format
    temp_file = Tempfile.new([File.basename(attachment.filename.to_s, ".*"), File.extname(attachment.filename.to_s)])
    temp_file.binmode
    temp_file.write(attachment.download)
    temp_file.rewind

    # Create a wrapper object that has the methods R2Service expects
    temp_file_wrapper = OpenStruct.new(
      tempfile: temp_file,
      original_filename: attachment.filename.to_s,
      content_type: attachment.content_type,
      size: attachment.byte_size
    )

    temp_file_wrapper
  end
end