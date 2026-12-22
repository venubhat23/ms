# Finds (or creates) the customer account for a mobile number that just passed
# OTP verification. Shared by the mobile API (POST /api/v1/mobile/auth/otp/verify)
# and the web customer login (/customer/login, OTP tab) so both land on the
# SAME account the customer gets with username + password:
#   1. A User with this mobile (any stored format) — must be an active
#      customer. A staff number (admin/agent/delivery) is allowed only when a
#      Customer has the same number: they log in as that Customer, never as
#      the staff user (:user is then the Customer itself, like the direct
#      Customer branch of POST /auth/login). Otherwise staff use a password.
#   2. No User but an existing Customer (created by admin, storefront, POS…)
#      — create the User login for that Customer instead of a duplicate.
#   3. Nobody — create a fresh User + Customer.
# Returns { user:, customer:, is_new_user: } or { error: }.
# With create: false (web login) step 3 is skipped and an unknown number gets
# { error:, not_found: true } instead of a new account.
class OtpLoginAccount
  NOT_FOUND_MESSAGE = 'No account found with this mobile number. Please check the number or create an account.'.freeze

  # Can this number log in by OTP? Checked BEFORE an SMS is sent, so unknown
  # or staff numbers never get a code. Returns nil when OK, else
  # { error:, not_found: true/false }.
  def self.check(mobile)
    user = find_by_mobile_variants(User, mobile)
    if user&.customer?
      return { error: 'Your account is inactive. Please contact support.', not_found: false } unless user.status
      return nil
    end

    customer = find_by_mobile_variants(Customer, mobile)
    return { error: 'This number is linked to a staff account. Please log in with your password.', not_found: false } if user && !customer
    return { error: NOT_FOUND_MESSAGE, not_found: true } unless customer
    return { error: 'Your account is inactive. Please contact support.', not_found: false } if customer.status == false
    nil
  end

  def self.find_by_mobile_variants(klass, formatted_mobile)
    variants = [
      formatted_mobile,
      "91#{formatted_mobile}",
      "+91#{formatted_mobile}",
      "+91 #{formatted_mobile}",
      "#{formatted_mobile[0..4]} #{formatted_mobile[5..9]}",
      "+91 #{formatted_mobile[0..4]} #{formatted_mobile[5..9]}"
    ]
    klass.where(mobile: variants).first
  end

  def self.find_or_create(mobile, create: true)
    user = find_by_mobile_variants(User, mobile)

    if user
      unless user.customer?
        customer = find_by_mobile_variants(Customer, mobile)
        return { error: 'This number is linked to a staff account. Please log in with username and password.' } unless customer
        return { error: 'Your account is inactive. Please contact support.' } if customer.status == false
        return { user: customer, customer: customer, is_new_user: false }
      end
      return { error: 'Your account is inactive. Please contact support.' } unless user.status

      customer = Customer.find_by(email: user.email) if user.email.present?
      customer ||= find_by_mobile_variants(Customer, mobile)
      is_new = false

      unless customer
        customer = Customer.new(
          first_name: user.first_name,
          last_name: user.last_name,
          email: user.email,
          mobile: mobile,
          is_registered_by_mobile: true
        )
        customer.password = Customer::DEFAULT_PASSWORD
        customer.save!(validate: false)
      end

      return { user: user, customer: customer, is_new_user: is_new }
    end

    existing_customer = find_by_mobile_variants(Customer, mobile)
    password = Customer::DEFAULT_PASSWORD

    if existing_customer
      email = existing_customer.email.presence
      email = nil if email && User.exists?(email: email)

      new_user = User.new(
        first_name: existing_customer.first_name.presence || 'Customer',
        last_name: existing_customer.last_name.presence || mobile[-4..-1],
        email: email || "#{mobile}@no-email.invalid",
        mobile: mobile,
        user_type: 'customer',
        status: true
      )
      new_user.password = password
      new_user.password_confirmation = password
      new_user.save!
      return { user: new_user, customer: existing_customer, is_new_user: false }
    end

    return { error: NOT_FOUND_MESSAGE, not_found: true } unless create

    ActiveRecord::Base.transaction do
      new_user = User.new(
        first_name: 'Customer',
        last_name: mobile[-4..-1],
        email: "#{mobile}@no-email.invalid",
        mobile: mobile,
        user_type: 'customer',
        status: true
      )
      new_user.password = password
      new_user.password_confirmation = password
      new_user.save!

      new_customer = Customer.new(
        first_name: new_user.first_name,
        last_name: new_user.last_name,
        email: new_user.email,
        mobile: mobile,
        is_registered_by_mobile: true
      )
      new_customer.password = password
      new_customer.save!(validate: false)

      { user: new_user, customer: new_customer, is_new_user: true }
    end
  end
end
