class Admin::StockMovementsController < Admin::ApplicationController
  before_action :authenticate_user!
  before_action :set_stock_movement, only: [:show]

  def index
    @stock_movements = StockMovement.eager_load(product: { image_attachment: :blob }) # one JOIN query
                                    .preload(product: { additional_images_attachments: :blob })

    # Apply filters
    if params[:product_id].present?
      @stock_movements = @stock_movements.where(product_id: params[:product_id])
      @selected_product = Product.find(params[:product_id])
    end

    if params[:reference_type].present?
      @stock_movements = @stock_movements.where(reference_type: params[:reference_type])
    end

    if params[:movement_type].present?
      @stock_movements = @stock_movements.where(movement_type: params[:movement_type])
    end

    if params[:date_from].present? && params[:date_to].present?
      @stock_movements = @stock_movements.where(created_at: params[:date_from]..params[:date_to])
    end

    if params[:search].present?
      @stock_movements = @stock_movements.joins(:product)
                                        .where("products.name ILIKE ? OR products.sku ILIKE ? OR stock_movements.notes ILIKE ?",
                                               "%#{params[:search]}%", "%#{params[:search]}%", "%#{params[:search]}%")
    end

    # Order by most recent
    total_count = @stock_movements.except(:eager_load, :preload).async_count
    @stock_movements = @stock_movements.recent.page(params[:page]).per(listing_per_page).load_async

    # For filter options (sent alongside the page query, not after it)
    @products = Product.where(id: StockMovement.select(:product_id)).order(:name).load_async
    reference_types = StockMovement.distinct.async_pluck(:reference_type)
    movement_types = StockMovement.distinct.async_pluck(:movement_type)

    StockMovement.preload_references(@stock_movements)
    # Seed Kaminari's memo so the footer does not COUNT again.
    @stock_movements.instance_variable_set(:@total_count, total_count.value)
    @reference_types = reference_types.value.compact.sort
    @movement_types = movement_types.value.compact.sort
  end

  def show
    @product = @stock_movement.product
    @related_movements = @product.stock_movements.recent.limit(20)
  end

  # API endpoint for product stock movements
  def product_movements
    @product = Product.find(params[:product_id])
    @movements = @product.stock_movements.includes(:product).recent.limit(50)

    render json: @movements.map do |movement|
      {
        id: movement.id,
        movement_type: movement.movement_type,
        movement_type_badge_class: movement.movement_type_badge_class,
        movement_type_icon: movement.movement_type_icon,
        quantity: movement.formatted_quantity,
        stock_before: movement.stock_before,
        stock_after: movement.stock_after,
        reference_description: movement.reference_description,
        notes: movement.notes,
        created_at: movement.created_at.strftime('%d %b %Y %I:%M %p')
      }
    end
  end

  # Stock summary by products
  def summary
    @products_with_movements = Product.joins(:stock_movements)
                                     .includes(:stock_movements, :category)
                                     .group('products.id')
                                     .order(:name)
                                     .page(params[:page])
                                     .per(listing_per_page)

    if params[:search].present?
      @products_with_movements = @products_with_movements.where(
        "products.name ILIKE ? OR products.sku ILIKE ?",
        "%#{params[:search]}%", "%#{params[:search]}%"
      )
    end

    if params[:stock_status].present?
      case params[:stock_status]
      when 'out_of_stock'
        @products_with_movements = @products_with_movements.select { |p| p.out_of_stock? }
      when 'low_stock'
        @products_with_movements = @products_with_movements.select { |p| p.low_stock? }
      when 'in_stock'
        @products_with_movements = @products_with_movements.select { |p| !p.out_of_stock? && !p.low_stock? }
      end
    end
  end

  private

  def set_stock_movement
    @stock_movement = StockMovement.find(params[:id])
  end
end
