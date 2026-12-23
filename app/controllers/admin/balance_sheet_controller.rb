class Admin::BalanceSheetController < Admin::ApplicationController
  def index
    @register = BalanceSheetRegister.new(from: params[:from], to: params[:to], type: params[:type], payment_mode: params[:payment_mode])
    rows = @register.rows
    per_page = listing_per_page
    @total_count = rows.size
    @total_pages = [(@total_count.to_f / per_page).ceil, 1].max
    @page = params[:page].to_i.clamp(1, @total_pages)
    @rows = rows.slice((@page - 1) * per_page, per_page) || []
  end
end
