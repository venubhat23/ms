class Customer::SessionsController < Customer::BaseController
  skip_before_action :authenticate_customer!, except: [:destroy]
  skip_before_action :ensure_customer_role, except: [:destroy]
  layout 'customer_auth'

  def new
    # Check if customer is already signed in before showing login form
    if session[:customer_id].present? && Customer.find_by(id: session[:customer_id])
      redirect_to customer_root_path and return
    end
    @otp_enabled = SystemSetting.otp_login_enabled?
  end

  def create
    customer = find_customer_by_credentials

    if customer&.authenticate(params[:password])
      sign_in_customer(customer)
      redirect_to customer_dashboard_path, notice: 'Successfully logged in!'
    elsif customer && authenticate_via_user_record(customer, params[:password])
      # Customer was registered via mobile — password lives on the User (Devise) record.
      # Sync it to the Customer record now so future logins use the direct path.
      customer.password = params[:password]
      customer.save(validate: false)
      sign_in_customer(customer)
      redirect_to customer_dashboard_path, notice: 'Successfully logged in!'
    else
      flash.now[:alert] = 'Invalid email/mobile or password.'
      @otp_enabled = SystemSetting.otp_login_enabled?
      @login_mode = 'password'
      render :new, status: :unprocessable_entity
    end
  end

  # POST /customer/login/otp/send (JSON) — texts a 6-digit OTP to the mobile.
  def send_otp
    unless SystemSetting.otp_login_enabled?
      return render json: { success: false, message: 'OTP login is currently disabled. Please use your password.' }, status: :forbidden
    end

    mobile = normalize_mobile_for_search(params[:mobile].to_s)
    unless mobile
      return render json: { success: false, message: 'Please enter a valid 10-digit mobile number.' }, status: :unprocessable_entity
    end

    # Only registered customers get a code — no SMS for unknown/staff numbers.
    if (problem = OtpLoginAccount.check(mobile))
      return render json: { success: false, message: problem[:error], not_found: problem[:not_found],
                            register_url: (customer_register_path if problem[:not_found]) },
                    status: problem[:not_found] ? :not_found : :forbidden
    end

    status, retry_after = OtpVerification.rate_limit_status(mobile)
    if status != :ok
      message = status == :cooldown ? "Please wait #{retry_after}s before requesting another OTP." : 'Too many OTP requests. Please try again later.'
      return render json: { success: false, message: message, retry_after: retry_after }, status: :too_many_requests
    end

    _record, otp_code = OtpVerification.generate!(mobile, purpose: 'login', request_ip: request.remote_ip)
    result = OtpSmsService.send_otp(mobile, otp_code)

    if result[:success]
      render json: { success: true, message: "OTP sent to +91 #{mobile[0..1]}XXXXXX#{mobile[-2..]}",
                     retry_after: OtpVerification::RESEND_COOLDOWN.to_i }
    else
      render json: { success: false, message: result[:error] || 'Failed to send OTP. Please try again.' }, status: :internal_server_error
    end
  end

  # POST /customer/login/otp/verify (JSON) — checks the OTP and signs in.
  def verify_otp
    unless SystemSetting.otp_login_enabled?
      return render json: { success: false, message: 'OTP login is currently disabled. Please use your password.' }, status: :forbidden
    end

    mobile = normalize_mobile_for_search(params[:mobile].to_s)
    otp_code = params[:otp].to_s.gsub(/\D/, '')
    if mobile.nil? || otp_code.length != OtpVerification::OTP_LENGTH
      return render json: { success: false, message: 'Please enter the 6-digit OTP.' }, status: :unprocessable_entity
    end

    case OtpVerification.verify(mobile, otp_code, purpose: 'login')
    when :verified
      result = OtpLoginAccount.find_or_create(mobile, create: false)
      if result[:error]
        return render json: { success: false, message: result[:error], not_found: result[:not_found],
                              register_url: (customer_register_path if result[:not_found]) },
                      status: result[:not_found] ? :not_found : :forbidden
      end

      sign_in_customer(result[:customer])
      flash[:notice] = result[:is_new_user] ? 'Welcome to Marali Santhe! Your account is ready.' : 'Successfully logged in!'
      render json: { success: true, redirect_url: customer_dashboard_path }
    when :expired
      render json: { success: false, message: 'OTP has expired. Please request a new one.' }, status: :unprocessable_entity
    when :too_many_attempts
      render json: { success: false, message: 'Too many incorrect attempts. Please request a new OTP.' }, status: :too_many_requests
    else
      render json: { success: false, message: 'Incorrect OTP. Please try again.' }, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordInvalid => e
    Rails.logger.error "Customer web OTP login failed for #{mobile}: #{e.message}"
    render json: { success: false, message: 'Could not sign you in. Please use your password or contact support.' }, status: :unprocessable_entity
  end

  def destroy
    sign_out_customer
    redirect_to customer_login_path, notice: 'Successfully logged out!'
  end

  def logout_redirect
    sign_out_customer
    redirect_to customer_login_path, notice: 'Successfully logged out!'
  end

  private

  def find_customer_by_credentials
    login = params[:email_or_mobile]&.strip&.downcase

    # Try email first
    customer = Customer.find_by('LOWER(email) = ?', login)

    # Try mobile if email not found
    if customer.nil? && login.present?
      formatted_mobile = normalize_mobile_for_search(login)
      customer = Customer.find_by(mobile: formatted_mobile) if formatted_mobile
    end

    customer
  end

  def normalize_mobile_for_search(mobile)
    return nil if mobile.blank?

    # Remove all non-digit characters
    clean_mobile = mobile.gsub(/\D/, '')

    # Handle different mobile number formats
    if clean_mobile.length == 10 && clean_mobile.match?(/\A[6-9]/)
      clean_mobile
    elsif clean_mobile.length == 12 && clean_mobile.start_with?('91')
      clean_mobile[2..-1]
    else
      nil
    end
  end

  def authenticate_via_user_record(customer, password)
    return false if customer.email.blank?
    user = User.find_by('LOWER(email) = ?', customer.email.downcase)
    user&.valid_password?(password) && user.status
  rescue => e
    Rails.logger.error "User fallback auth error for #{customer.email}: #{e.message}"
    false
  end
end