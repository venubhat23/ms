class Invoice < ApplicationRecord
  belongs_to :customer, optional: true
  belongs_to :created_by_user, class_name: 'User', foreign_key: 'created_by', optional: true
  has_many :invoice_items, dependent: :destroy

  accepts_nested_attributes_for :invoice_items, allow_destroy: true, reject_if: :all_blank

  enum :status, { draft: 'draft', sent: 'sent', paid: 'paid', overdue: 'overdue', cancelled: 'cancelled' }
  enum :payment_status, { unpaid: 0, partially_paid: 1, fully_paid: 2 }

  # Guarded like the lead.rb/booking.rb uniqueness fixes: invoice_number is
  # set once at creation and never changes, so re-checking uniqueness on every
  # update (payment recording, status changes, etc.) was a needless query.
  validates :invoice_number, presence: true, uniqueness: true, if: :will_save_change_to_invoice_number?
  validates :total_amount, presence: true, numericality: { greater_than: 0 }
  validates :invoice_date, presence: true

  before_validation :generate_invoice_number, on: :create
  before_validation :calculate_total_from_items
  before_create :generate_share_token
  after_update :sync_booking_payment_status, if: :saved_change_to_payment_status?
  after_update :sync_booking_delivery_charge, if: :saved_change_to_delivery_charge?

  scope :for_month, ->(month, year) { where(invoice_date: Date.new(year, month).beginning_of_month..Date.new(year, month).end_of_month) }

  # Keeps the originating Booking's payment_status/label in sync when an invoice is
  # marked paid (or unpaid) from the invoices screen, mirroring Booking#sync_invoice_payment_status.
  def sync_booking_payment_status
    return if invoice_number.blank?

    booking = Booking.find_by(invoice_number: invoice_number)
    return unless booking

    target_status = case payment_status
                     when 'fully_paid' then 'paid'
                     when 'partially_paid' then 'partially_paid'
                     else 'unpaid'
                     end

    booking.update(payment_status: target_status) unless booking.payment_status == target_status
  end

  # Keeps the originating Booking's shipping_charges in sync when the delivery charge is
  # edited from the invoice screen, mirroring Booking#sync_invoice_delivery_charge.
  def sync_booking_delivery_charge
    return if invoice_number.blank?

    booking = Booking.find_by(invoice_number: invoice_number)
    return unless booking
    return if booking.shipping_charges.to_f == delivery_charge.to_f

    booking.update(shipping_charges: delivery_charge)
  end

  # Booking sharing this invoice_number (walk-in name/phone/address source).
  # Memoized; listing pages can assign it in bulk via related_booking= to
  # avoid one lookup per invoice.
  def related_booking
    return @related_booking if defined?(@related_booking)

    @related_booking = Booking.find_by(invoice_number: invoice_number)
  end
  attr_writer :related_booking

  # Get customer display name (customer or walk-in from booking)
  def customer_display_name
    return customer.display_name if customer.present?

    # For walk-in customers, get name from related booking
    return related_booking.customer_name if related_booking&.customer_name.present?

    'Walk-in Customer'
  end

  # Get customer address (customer or walk-in from booking)
  def customer_address
    return customer.address if customer&.address.present?

    # For walk-in customers, get address from related booking
    return related_booking.delivery_address if related_booking&.delivery_address.present?

    'Walk-in Address'
  end

  # Get customer mobile (customer or walk-in from booking)
  def customer_mobile
    return customer.mobile if customer&.mobile.present?

    # For walk-in customers, get mobile from related booking
    return related_booking.customer_phone if related_booking&.customer_phone.present?

    nil
  end

  def generate_share_token!
    self.share_token = SecureRandom.urlsafe_base64(32)
    save!
  end

  def formatted_number
    invoice_number
  end

  def customer_name
    "#{customer&.first_name} #{customer&.last_name}".strip
  end

  def customer_phone
    customer&.mobile
  end

  def customer_email
    customer&.email
  end

  def overdue?
    due_date && due_date < Date.current && payment_status != 'fully_paid'
  end

  def remaining_amount
    total_amount - (paid_amount || 0)
  end

  def paid_percentage
    return 0 if total_amount.zero?
    ((paid_amount || 0) / total_amount * 100).round(2)
  end

  def fully_paid?
    payment_status == 'fully_paid' || remaining_amount <= 0
  end

  def partially_paid?
    payment_status == 'partially_paid' || (paid_amount && paid_amount > 0 && paid_amount < total_amount)
  end

  private

  def generate_invoice_number
    return if invoice_number.present?

    self.invoice_number = Invoice.next_invoice_number(invoice_date || Date.current)
  end

  public

  # ── Invoice numbering ────────────────────────────────────────────────
  # Format: MSINV + MM (invoice month) + YY (invoice year) + 5-digit serial,
  # e.g. MSINV042600001 = April 2026, serial 1.
  # The serial runs for the whole Indian financial year (1 Apr – 31 Mar) and
  # only resets on 1 April; MM/YY are just the invoice's month and year.
  #   Apr 2026 1st → MSINV042600001, May → MSINV0526000NN (continues), …
  #   Jan 2027     → MSINV0127NNNNN, … 1 Apr 2027 → MSINV042700001.
  INVOICE_PREFIX = "MSINV".freeze
  # Serial already used in a financial year before the MSINV format went live.
  # FY 2026-27: last old-format invoice was INV-12-00001, so the first MSINV
  # invoice is MSINV122600002 and the series continues (Jan 2027 → MSINV0127…).
  SERIAL_CARRY_FORWARD = { Date.new(2026, 4, 1) => 1 }.freeze

  INVOICE_NUMBER_REGEX = /\A#{INVOICE_PREFIX}(\d{2})(\d{2})(\d{5,})\z/

  def self.financial_year_range(date)
    date = date.to_date
    start_year = date.month >= 4 ? date.year : date.year - 1
    Date.new(start_year, 4, 1)..Date.new(start_year + 1, 3, 31)
  end

  # Next number for an invoice dated +date+. Serialised with a transaction-level
  # advisory lock so two invoices created at once can't get the same serial.
  def self.next_invoice_number(date = Date.current)
    date = (date || Date.current).to_date
    fy   = financial_year_range(date)

    connection.execute("SELECT pg_advisory_xact_lock(#{connection.quote(42_0401)})") if connection.transaction_open?

    in_fy = where("COALESCE(invoices.invoice_date, invoices.created_at::date) BETWEEN ? AND ?", fy.first, fy.last)

    max_serial = in_fy.where("invoice_number ~ ?", "^#{INVOICE_PREFIX}[0-9]{9,}$")
                      .pluck(Arel.sql("MAX(CAST(SUBSTRING(invoice_number FROM #{INVOICE_PREFIX.length + 5}) AS INTEGER))"))
                      .first.to_i

    serial = [max_serial, SERIAL_CARRY_FORWARD.fetch(fy.first, 0)].max + 1
    candidate = format_invoice_number(date, serial)
    candidate = format_invoice_number(date, serial += 1) while exists?(invoice_number: candidate)
    candidate
  end

  def self.format_invoice_number(date, serial)
    "#{INVOICE_PREFIX}#{date.strftime('%m%y')}#{serial.to_s.rjust(5, '0')}"
  end

  # Kept for older callers (invoice_check): month of the current/given year.
  def self.generate_invoice_number_for_month(month, year = Date.current.year)
    next_invoice_number(Date.new(year, month.to_i, 1))
  end

  private

  def generate_share_token
    return if share_token.present?
    self.share_token = SecureRandom.urlsafe_base64(32)
  end

  private

  def calculate_total_from_items
    # Only recalculate if invoice_items are present and changed
    if invoice_items.any? || (respond_to?(:invoice_items_attributes) && invoice_items_attributes.present?)
      new_total = 0

      # Calculate from existing items
      invoice_items.each do |item|
        next if item.marked_for_destruction?
        new_total += line_amount_with_tax(item.product, item.quantity, item.unit_price)
      end

      # Add new items from nested attributes if present
      if respond_to?(:invoice_items_attributes) && invoice_items_attributes.present?
        invoice_items_attributes.each do |_, attrs|
          next if attrs['_destroy'] == '1' || attrs[:_destroy] == '1'
          next if attrs['id'].present? || attrs[:id].present? # Skip existing items already counted

          quantity = (attrs['quantity'] || attrs[:quantity] || 0).to_f
          unit_price = (attrs['unit_price'] || attrs[:unit_price] || 0).to_f
          product = Product.find_by(id: attrs['product_id'] || attrs[:product_id])
          new_total += line_amount_with_tax(product, quantity, unit_price)
        end
      end

      self.total_amount = new_total + delivery_charge.to_f if new_total > 0
    end
  end

  # unit_price is pre-GST; the line total includes GST, at the same rate the
  # invoice view uses, so the stored total matches what the invoice shows.
  def line_amount_with_tax(product, quantity, unit_price)
    base = quantity.to_f * unit_price.to_f
    return base unless product&.gst_enabled

    rate = if product.cgst_percentage.present? && product.sgst_percentage.present?
             product.cgst_percentage.to_f + product.sgst_percentage.to_f + product.igst_percentage.to_f
           else
             product.gst_percentage.to_f
           end
    base * (1 + rate / 100.0)
  end
end
