# Variant details of a sold line (BookingItem, OrderItem) for invoices and APIs.
module VariantDisplay
  extend ActiveSupport::Concern

  # The phone app places orders without product_variant_id, so fall back to the
  # product's variant sold at exactly this item's price — only if just one is.
  # Display only: stock and GST keep using the saved product_variant.
  def display_variant
    return product_variant if product_variant

    paid = price.to_f.round(2)
    return unless paid.positive?

    matches = (product&.product_variants || []).select do |v|
      [v.effective_price, v.selling_price].any? { |p| p.to_f.round(2) == paid }
    end
    matches.first if matches.one?
  end

  # "2 x 500 Gram" with a variant, otherwise quantity and unit ("1 Kg").
  def quantity_label
    count = quantity.to_f.round(3).to_s.sub(/\.0\z/, '')
    variant = display_variant
    variant ? "#{count} x #{variant.label}" : "#{count} #{product&.unit_type || 'PCS'}"
  end

  # Variant fields shared by every booking/order API response.
  def variant_api_data
    variant = display_variant
    {
      product_variant_id: product_variant_id,
      variant_label: variant&.label,
      quantity_label: quantity_label,
      variant: variant && { id: variant.id, label: variant.label, weight: variant.weight.to_f, unit: variant.unit }
    }
  end
end
