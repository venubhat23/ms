# Public API for other websites and apps. No login and no API key, so nothing
# here may expose customer details, wholesale prices or a list of orders.
class Api::V1::Public::BaseController < ActionController::API
  include ApiAmountRounding

  BRAND_NAME = 'Marali Santhe'.freeze
  # In-process on purpose: Rails.cache is a table in the remote database.
  RATE_STORE = ActiveSupport::Cache::MemoryStore.new(size: 8.megabytes)

  class ApiError < StandardError
    attr_reader :code, :status, :details

    def initialize(code, message, status: :unprocessable_entity, details: nil)
      super(message)
      @code = code
      @status = status
      @details = details
    end
  end

  before_action :set_cors_headers
  rate_limit to: 120, within: 1.minute, store: RATE_STORE, name: 'all', with: -> { too_many_requests }

  rescue_from StandardError do |e|
    Rails.logger.error "Public API error: #{e.class} #{e.message}\n#{e.backtrace&.first(15)&.join("\n")}"
    render_error('server_error', 'Something went wrong. Please try again.', :internal_server_error)
  end
  rescue_from ApiError do |e|
    render_error(e.code, e.message, e.status, e.details)
  end
  rescue_from ActionDispatch::Http::Parameters::ParseError do
    render_error('invalid_json', 'The request body is not valid JSON.', :bad_request)
  end

  def preflight
    head :no_content
  end

  def not_found
    render_error('not_found', 'No such API endpoint.', :not_found)
  end

  private

  def set_cors_headers
    headers['Access-Control-Allow-Origin'] = '*'
    headers['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS'
    headers['Access-Control-Allow-Headers'] = 'Content-Type, Accept'
    headers['Access-Control-Max-Age'] = '86400'
  end

  def too_many_requests
    headers['Retry-After'] = '60'
    render_error('too_many_requests', 'Too many requests. Please try again in a minute.', :too_many_requests)
  end

  def render_error(code, message, status, details = nil)
    error = { code: code, message: message }
    error[:details] = details if details.present?
    render json: { success: false, error: error }, status: status
  end

  def text_param(value)
    value.is_a?(String) || value.is_a?(Numeric) ? value.to_s.delete("\u0000").strip : ''
  end

  def absolute_url(url)
    return if url.blank?

    url.start_with?('/') ? "#{request.base_url}#{url}" : url.gsub(' ', '%20')
  end

  def brand_data
    @brand_data ||= { name: BRAND_NAME, logo_url: absolute_url(SystemSetting.business_settings.logo_display_url) }
  end
end
