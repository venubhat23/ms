class BookingItem < ApplicationRecord
  belongs_to :booking, counter_cache: true
  belongs_to :product
  belongs_to :product_variant, optional: true
  has_many :credit_note_items, dependent: :restrict_with_error

  # Overrides the stock-movement note when restore_product_stock runs for a
  # credit-note return instead of a removed line.
  attr_accessor :restock_note

  validates :quantity, presence: true, numericality: { greater_than: 0 }
  validates :price, presence: true, numericality: { greater_than_or_equal_to: 0 }
  # Guarded like the lead.rb uniqueness fix: this fires an extra SUM query
  # against stock_batches, so only run it when quantity/product actually
  # changed (including on create) instead of on every save.
  validate :check_stock_availability, if: -> { will_save_change_to_quantity? || will_save_change_to_product_id? }

  before_save :calculate_total
  after_create :reduce_product_stock
  after_update :handle_quantity_change, if: :saved_change_to_quantity?
  after_destroy :restore_product_stock

  def calculate_total
    self.total = quantity * price
  end

  # Unit price actually charged for this line (no per-line discounts here).
  def discounted_unit_price
    price.to_f
  end

  # Put `qty` units of this line back into stock because the customer returned
  # them (Credit Note). Reuses restore_product_stock on a throwaway copy of the
  # line, so the booking line itself is not changed.
  def restock_return!(qty, note: nil)
    return if qty.to_f <= 0

    returned = BookingItem.new(booking: booking, product_id: product_id,
                               product_variant_id: product_variant_id, quantity: qty)
    returned.restock_note = note
    returned.send(:restore_product_stock)
  end

  # Effective GST % for this line — the single rule used by Booking totals
  # and the invoices. A variant's own GST % wins (falling back to the
  # product's) even when the product itself has GST switched off, since
  # multi-quantity products keep GST only on their variants; this matches
  # what the admin booking screen charges (ProductVariant#effective_gst_percentage).
  # variant/prod can be passed in from a batched lookup to avoid a query per item.
  def gst_rate(variant: product_variant, prod: product)
    if variant
      variant.effective_gst_percentage.to_f
    elsif prod&.gst_enabled
      prod.gst_percentage.to_f
    else
      0.0
    end
  end

  # Variant to show on invoices and in the APIs. The phone app places orders
  # without product_variant_id, so fall back to the product's variant sold at
  # exactly this item's price — only if just one is. Display only: stock and GST
  # keep using the saved product_variant.
  def display_variant
    return product_variant if product_variant

    paid = price.to_f.round(2)
    return unless paid.positive?

    matches = (product&.product_variants || []).select do |v|
      [v.effective_price, v.selling_price].any? { |p| p.to_f.round(2) == paid }
    end
    matches.first if matches.one?
  end

  # Variant fields shared by every booking API response.
  def variant_api_data
    variant = display_variant
    {
      product_variant_id: product_variant_id,
      variant_label: variant&.label,
      variant: variant && { id: variant.id, label: variant.label, weight: variant.weight.to_f, unit: variant.unit }
    }
  end

  # Variant products keep their on-hand count on product_variants.available_stock
  # (what the booking screen, storefront and product summary show), separately
  # from the product-level stock_batches every stock path deducts. Those paths
  # call this to move the variant by the same amount — it used to be skipped
  # (only the mobile checkout did it by hand), so selling a variant never
  # lowered its stock. Allowed to go negative, like the batches on oversell.
  def adjust_variant_stock!(delta)
    delta = delta.to_f.round
    return if product_variant_id.blank? || delta.zero?

    ProductVariant.where(id: product_variant_id)
                  .update_all(["available_stock = available_stock + ?", delta])
    MobileApiCache.bust_products!
  end

  private

  # Allocation-at-delivery mode: the booking's stock was deducted when it was
  # placed, so a later quantity edit moves stock by the difference.
  def adjust_central_allocation_for_quantity_change
    return unless booking&.central_stock_allocated?

    difference = quantity.to_f - quantity_previously_was.to_f
    if difference.positive?
      booking.allocate_central_quantity!(self, difference)
    elsif difference.negative?
      booking.restore_central_quantity!(self, -difference)
    end
  end

  def check_stock_availability
    return unless quantity.present? && product.present?
    # skip_stock_check bookings (storefront/mobile pre-bookings, and the
    # franchise-stock-request approval booking) are always allowed to
    # oversell. Otherwise, allocation-at-delivery mode skips this check for
    # customer sales — but not for an admin-side wholesale Franchise Booking,
    # which deducts central stock at creation (see reduce_product_stock) and
    # so still needs its availability validated up front.
    return if booking&.skip_stock_check ||
              (SystemSetting.stock_allocation_at_delivery_enabled? && !booking&.franchise_wholesale_pricing?)

    available_stock = stock_batches_scope.sum(:quantity_remaining)

    if persisted? && quantity_changed?
      available_stock += quantity_was
    end

    if quantity > available_stock
      store_label = booking_store_id.present? ? 'in this store' : 'in stock'
      errors.add(:quantity, "only #{available_stock.to_i} units available #{store_label}")
    end
  end

  def reduce_product_stock
    return unless quantity.present? && product.present?
    # Stock allocation deferred to delivery/franchise-assignment time (see
    # Booking#allocate_inventory_at_delivery) — nothing to reduce yet.
    #
    # Exception: an admin-side wholesale "Franchise Booking" — the one built
    # by FranchiseStockRequest#approve! and by admin/bookings/new's Franchise
    # Booking toggle — is a real stock movement OUT of the main store the
    # moment it's created/approved, not a customer sale awaiting delivery. It
    # always deducts central stock now regardless of this setting, going
    # negative if the main store is short (the skip_stock_check overflow
    # branch below). Booking#allocate_inventory_at_delivery skips these to
    # avoid a second deduction.
    if SystemSetting.stock_allocation_at_delivery_enabled? && !booking&.franchise_wholesale_pricing?
      # A line added to a booking whose stock was already deducted at
      # placement (Booking#allocate_inventory_at_delivery) is deducted now;
      # otherwise the booking-level pass picks it up when it runs.
      booking.allocate_central_quantity!(self, quantity) if booking&.central_stock_allocated?
      return
    end

    current_stock = stock_batches_scope.sum(:quantity_remaining)
    remaining_to_allocate = quantity.to_f
    total_allocated = 0.0
    last_batch = nil

    stock_batches_scope.each do |batch|
      break if remaining_to_allocate <= 0

      if batch.quantity_remaining > 0
        allocation = [remaining_to_allocate, batch.quantity_remaining].min
        batch.quantity_remaining -= allocation
        remaining_to_allocate -= allocation
        total_allocated += allocation
        batch.status = 'exhausted' if batch.quantity_remaining <= 0
        batch.save!
        last_batch = batch

        Rails.logger.info "Allocated #{allocation} units from Batch ##{batch.id} (store: #{batch.store_id.inspect})"
      end
    end

    # Non-admin channels (skip_stock_check) are allowed to oversell: push the
    # unmet shortfall onto a batch as negative remaining stock instead of
    # leaving it unallocated, so product.stock actually reflects the deficit.
    if remaining_to_allocate > 0 && booking&.skip_stock_check
      overflow_batch = last_batch || stock_batches_scope.last || product.stock_batches.order(:batch_date, :created_at).last
      if overflow_batch
        # update_columns (not save!) because this deliberately pushes
        # quantity_remaining negative to record the oversell/pre-booking
        # deficit — StockBatch's own `quantity_remaining >= 0` validation
        # would otherwise raise here for exactly the 0-stock case this
        # branch exists to handle (e.g. a Pre Booking order).
        overflow_batch.update_columns(
          quantity_remaining: overflow_batch.quantity_remaining - remaining_to_allocate,
          status: 'exhausted'
        )
      end
      total_allocated += remaining_to_allocate
      remaining_to_allocate = 0
    end

    # new_stock is the post-allocation total for this same (possibly
    # store-scoped) query — computable in Ruby from what was just allocated
    # instead of re-querying with .reload.sum. product.total_batch_stock is a
    # DIFFERENT (always all-store) aggregate used for the denormalized
    # products.stock column; when this allocation wasn't store-scoped to
    # begin with, the two are the same number and total_batch_stock's own
    # query can be skipped too.
    new_stock = current_stock - total_allocated
    new_total_batch_stock = booking_store_id.present? ? product.total_batch_stock : new_stock
    product.update_column(:stock, new_total_batch_stock)

    store_note = booking_store_id.present? ? " at #{booking.store.name}" : ''
    # save!(validate: false): a skip_stock_check (e.g. Pre Booking) order can
    # legitimately push stock_after negative — StockMovement's own
    # `stock_after >= 0` validation would otherwise raise here and abort the
    # whole booking save (see the overflow_batch fix above for the same
    # reasoning).
    product.stock_movements.new(
      reference_type: 'booking',
      reference_id: booking.id,
      movement_type: 'consumed',
      quantity: -quantity.to_f,
      stock_before: current_stock,
      stock_after: new_stock,
      notes: "Stock consumed for booking#{store_note}: #{product.name} (Qty: #{quantity})"
    ).save!(validate: false)

    adjust_variant_stock!(-quantity.to_f)

    Rails.logger.info "Reduced stock for Product ##{product.id} by #{quantity}. New store stock: #{new_stock}"
  end

  def handle_quantity_change
    return unless quantity_previously_changed? && product.present?
    if SystemSetting.stock_allocation_at_delivery_enabled?
      adjust_central_allocation_for_quantity_change
      return
    end

    old_quantity = quantity_previously_was || 0
    new_quantity = quantity
    quantity_difference = new_quantity - old_quantity
    current_stock = stock_batches_scope.sum(:quantity_remaining)
    net_change = 0.0

    if quantity_difference > 0
      remaining_to_allocate = quantity_difference.to_f
      last_batch = nil

      stock_batches_scope.each do |batch|
        break if remaining_to_allocate <= 0

        if batch.quantity_remaining > 0
          allocation = [remaining_to_allocate, batch.quantity_remaining].min
          batch.quantity_remaining -= allocation
          remaining_to_allocate -= allocation
          net_change -= allocation
          batch.status = 'exhausted' if batch.quantity_remaining <= 0
          batch.save!
          last_batch = batch
        end
      end

      # See reduce_product_stock for why non-admin channels overflow negative
      # instead of leaving the increase unallocated.
      if remaining_to_allocate > 0 && booking&.skip_stock_check
        overflow_batch = last_batch || stock_batches_scope.last || product.stock_batches.order(:batch_date, :created_at).last
        if overflow_batch
          # update_columns (not save!) — see reduce_product_stock for why.
          overflow_batch.update_columns(
            quantity_remaining: overflow_batch.quantity_remaining - remaining_to_allocate,
            status: 'exhausted'
          )
        end
        net_change -= remaining_to_allocate
        remaining_to_allocate = 0
      end
    elsif quantity_difference < 0
      quantity_to_restore = quantity_difference.abs.to_f

      restore_scope = booking_store_id.present? \
        ? product.stock_batches.where(store_id: booking_store_id).order(:batch_date, :created_at) \
        : product.stock_batches.order(:batch_date, :created_at)

      restore_scope.reverse_each do |batch|
        break if quantity_to_restore <= 0

        if batch.status == 'exhausted'
          batch.quantity_remaining += quantity_to_restore
          batch.status = 'active'
          batch.save!
          net_change += quantity_to_restore
          break
        elsif batch.status == 'active'
          batch.quantity_remaining += quantity_to_restore
          batch.save!
          net_change += quantity_to_restore
          break
        end
      end
    end

    # See reduce_product_stock for why this avoids a .reload.sum round trip.
    new_stock = current_stock + net_change
    new_total_batch_stock = booking_store_id.present? ? product.total_batch_stock : new_stock
    product.update_column(:stock, new_total_batch_stock)

    # Create stock movement record for the change
    if quantity_difference != 0
      movement_type = quantity_difference > 0 ? 'consumed' : 'adjusted'
      movement_quantity = quantity_difference > 0 ? -quantity_difference.abs : quantity_difference.abs

      # save!(validate: false) — see reduce_product_stock for why.
      product.stock_movements.new(
        reference_type: 'booking',
        reference_id: booking.id,
        movement_type: movement_type,
        quantity: movement_quantity,
        stock_before: current_stock,
        stock_after: new_stock,
        notes: "Booking item quantity changed from #{old_quantity} to #{new_quantity}"
      ).save!(validate: false)
    end

    adjust_variant_stock!(-quantity_difference.to_f)
  end

  def restore_product_stock
    return unless quantity.present? && product.present?
    if SystemSetting.stock_allocation_at_delivery_enabled?
      # Line removed from an already-deducted booking: give its stock back.
      booking.restore_central_quantity!(self, quantity) if booking&.central_stock_allocated?
      return
    end

    current_stock = stock_batches_scope.sum(:quantity_remaining)
    quantity_to_restore = quantity.to_f
    net_change = 0.0

    restore_scope = booking_store_id.present? \
      ? product.stock_batches.where(store_id: booking_store_id).order(:batch_date, :created_at) \
      : product.stock_batches.order(:batch_date, :created_at)

    restore_scope.reverse_each do |batch|
      break if quantity_to_restore <= 0

      if batch.status == 'exhausted'
        batch.quantity_remaining += quantity_to_restore
        batch.status = 'active'
        batch.save!
        net_change += quantity_to_restore
        break
      elsif batch.status == 'active'
        batch.quantity_remaining += quantity_to_restore
        batch.save!
        net_change += quantity_to_restore
        break
      end
    end

    # See reduce_product_stock for why this avoids a .reload.sum round trip.
    new_stock = current_stock + net_change
    new_total_batch_stock = booking_store_id.present? ? product.total_batch_stock : new_stock
    product.update_column(:stock, new_total_batch_stock)

    # save!(validate: false) — see reduce_product_stock for why (stock_after
    # can still be negative here if the product's stock was already in
    # deficit from an earlier oversold/pre-booked item).
    product.stock_movements.new(
      reference_type: 'booking',
      reference_id: booking.id,
      movement_type: 'adjusted',
      quantity: quantity.to_f,
      stock_before: current_stock,
      stock_after: new_stock,
      notes: restock_note.presence || "Stock restored from cancelled booking item: #{product.name} (Qty: #{quantity})"
    ).save!(validate: false)

    adjust_variant_stock!(quantity.to_f)

    Rails.logger.info "Restored stock for Product ##{product.id} by #{quantity}. New stock: #{new_stock}"
  end

  def booking_store_id
    booking&.store_id
  end

  def stock_batches_scope
    if booking_store_id.present?
      product.stock_batches.active.where(store_id: booking_store_id).order(:batch_date, :created_at)
    else
      product.stock_batches.active.order(:batch_date, :created_at)
    end
  end
end
