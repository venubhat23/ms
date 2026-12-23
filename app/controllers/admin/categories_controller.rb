class Admin::CategoriesController < Admin::ApplicationController
  before_action :set_category, only: [:show, :edit, :update, :destroy, :toggle_status]
  before_action :authenticate_user!

  def index
    @categories = Category.includes(:products, image_attachment: :blob)
                         .order(:display_order, :name)

    if params[:search].present?
      @categories = @categories.where('name ILIKE ?', "%#{params[:search]}%")
    end

    if params[:status].present?
      @categories = @categories.where(status: params[:status] == 'active')
    end

    @categories = @categories.page(params[:page]).per(listing_per_page)
  end

  def show
    products_count = @category.products.async_count
    @products = Product.preload_batch_stock(@category.products.eager_load(:category, image_attachment: :blob).recent.limit(10))
    @products_count = products_count.value
  end

  def new
    @category = Category.new
  end

  def create
    @category = Category.new(category_params)

    if @category.save
      redirect_to admin_category_path(@category), notice: 'Category was successfully created.'
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @category.update(category_params)
      redirect_to admin_category_path(@category), notice: 'Category was successfully updated.'
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    products_count = @category.products.count

    if products_count > 0
      # Delete all products in this category first
      @category.products.destroy_all
      flash_message = "Category '#{@category.name}' and #{products_count} product(s) have been deleted successfully."
    else
      flash_message = "Category '#{@category.name}' was successfully deleted."
    end

    # Safely remove the category and its image
    @category.image.purge_later if @category.image.attached?
    @category.destroy

    redirect_to admin_categories_path, notice: flash_message
  end

  def toggle_status
    @category.update(status: !@category.status)
    respond_to do |format|
      format.json { render json: { status: @category.status, message: "Category #{@category.status? ? 'activated' : 'deactivated'} successfully" } }
      format.html { redirect_to admin_categories_path, notice: "Category #{@category.status? ? 'activated' : 'deactivated'} successfully" }
    end
  end

  private

  def set_category
    @category = Category.find(params[:id])
  end

  def category_params
    params.require(:category).permit(:name, :description, :image, :status, :display_order)
  end
end