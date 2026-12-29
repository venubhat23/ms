module GstCalculatorHelper
  # GST-inclusive price extraction — single source of truth used by show, edit, invoice views.
  # Prices stored on booking items already include GST.
  # Formula: tax = price × rate / (100 + rate),  base = price − tax

  # Returns aggregate summary for a collection of booking items.
  # { base:, tax:, cgst:, sgst:, igst:, avg_tax_rate:, tax_display: }
  def gst_booking_summary(booking_items)
    base = 0.0; tax = 0.0; cgst = 0.0; sgst = 0.0; igst = 0.0
    total_rate = 0.0; gst_count = 0

    Array(booking_items).each do |item|
      t = gst_item_totals(item)
      base  += t[:base];  tax  += t[:tax]
      cgst  += t[:cgst];  sgst += t[:sgst];  igst += t[:igst]
      if t[:gst_rate] > 0
        total_rate += t[:gst_rate]
        gst_count  += 1
      end
    end

    avg = gst_count > 0 ? (total_rate / gst_count.to_f).round(2) : 0
    { base: base.round(2), tax: tax.round(2),
      cgst: cgst.round(2), sgst: sgst.round(2), igst: igst.round(2),
      avg_tax_rate: avg,
      tax_display: avg.to_i == avg ? avg.to_i : avg }
  end

  # Small "Variant: 500 Gram" line shown under the product name on invoices.
  # Blank when the item has no variant, or it can't be told which one it was.
  def invoice_variant_line(item)
    variant = item.display_variant if item.respond_to?(:display_variant)
    return if variant.nil?

    content_tag(:div, "Variant: #{variant.label}",
                style: 'font-size:10px;font-weight:normal;color:#666;margin-top:2px;')
  end

  # QTY cell: "2 x 500 Gram" for an item with a variant (its saved weight and
  # unit), otherwise the plain quantity with the given unit.
  def invoice_quantity(item, unit: item.product&.unit_type || 'PCS')
    variant = item.display_variant if item.respond_to?(:display_variant)
    return [item.quantity, unit].compact.join(' ') if variant.nil?

    "#{number_with_precision(item.quantity, precision: 3, strip_insignificant_zeros: true)} x #{variant.label}"
  end

  # "Per" cell: what one unit of the rate buys.
  def invoice_rate_unit(item)
    variant = item.display_variant if item.respond_to?(:display_variant)
    variant&.label || item.product&.unit_type || 'PCS'
  end

  # Total quantity. Pack sizes differ once variants are involved, so no unit then.
  def invoice_total_quantity(items)
    total = items.sum(&:quantity)
    if items.any? { |i| i.respond_to?(:display_variant) && i.display_variant }
      return number_with_precision(total, precision: 3, strip_insignificant_zeros: true)
    end

    "#{total} #{items.first&.product&.unit_type || 'PCS'}"
  end

  # The public invoice's rows are a saved JSON copy without variants. Takes the
  # matching booking item out of booking_items, so two rows of one product each
  # get their own variant. nil when there is no match.
  def take_invoice_snapshot_item(row, booking_items)
    index = booking_items.index do |i|
      i.product_id == row['product_id'].to_i && i.price.to_f.round(2) == row['price'].to_f.round(2)
    end
    booking_items.delete_at(index) if index
  end

  # Returns per-rate CGST/SGST groupings for the invoice tax table.
  # { cgst: { rate => amount }, sgst: { rate => amount } }
  def gst_rate_groups(booking_items)
    cgst_groups = {}
    sgst_groups = {}

    Array(booking_items).each do |item|
      t = gst_item_totals(item)
      next unless t[:gst_rate] > 0

      cr = t[:cgst_rate]; sr = t[:sgst_rate]
      cgst_groups[cr] = (cgst_groups[cr] || 0) + t[:cgst] if cr > 0
      sgst_groups[sr] = (sgst_groups[sr] || 0) + t[:sgst] if sr > 0
    end

    { cgst: cgst_groups, sgst: sgst_groups }
  end

  # Returns GST breakdown for a single booking item.
  # { base:, tax:, cgst:, sgst:, igst:, gst_rate:, cgst_rate:, sgst_rate: }
  def gst_item_totals(item)
    qty        = item.quantity.to_f
    unit_price = (item.price || 0).to_f

    # Variant-aware (see BookingItem#gst_rate) — a variant's own GST % used
    # to be ignored here, so multi-quantity products printed 0% tax.
    total_rate = item.respond_to?(:gst_rate) ? item.gst_rate : (item.product&.gst_enabled ? item.product.gst_percentage.to_f : 0.0)

    unless total_rate > 0
      return { base: (unit_price * qty).round(2), tax: 0.0,
               cgst: 0.0, sgst: 0.0, igst: 0.0,
               gst_rate: 0.0, cgst_rate: 0.0, sgst_rate: 0.0 }
    end

    # The product's custom CGST/SGST split only applies when the line is
    # actually taxed at the product's own rate (not a variant override).
    product_rate_applies = item.product&.gst_enabled && item.product.gst_percentage.to_f == total_rate
    if product_rate_applies && item.product.cgst_percentage.present? && item.product.sgst_percentage.present?
      cgst_rate  = item.product.cgst_percentage.to_f
      sgst_rate  = item.product.sgst_percentage.to_f
      igst_rate  = item.product.igst_percentage.to_f
      total_rate = cgst_rate + sgst_rate + igst_rate
    else
      cgst_rate = total_rate / 2.0
      sgst_rate = total_rate / 2.0
      igst_rate = 0.0
    end

    # Exact extraction (no whole-rupee rounding) so booking pages show the
    # same GST as the invoice, whose base unit_price is price / (1 + rate).
    line_total = unit_price * qty
    item_tax   = (line_total * total_rate / (100 + total_rate)).round(2)
    item_base  = line_total - item_tax

    cgst_amt = (item_tax * cgst_rate / total_rate).round(2)
    sgst_amt = (item_tax * sgst_rate / total_rate).round(2)
    igst_amt = (item_tax * igst_rate / total_rate).round(2)
    # Absorb any rounding residual into CGST
    diff = item_tax.round(2) - cgst_amt - sgst_amt - igst_amt
    cgst_amt += diff if diff != 0

    { base: item_base.round(2), tax: item_tax.round(2),
      cgst: cgst_amt, sgst: sgst_amt, igst: igst_amt,
      gst_rate: total_rate, cgst_rate: cgst_rate, sgst_rate: sgst_rate }
  end
end
