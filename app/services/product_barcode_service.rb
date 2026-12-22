# Maps printed QR / barcode numbers to products, and finds the product for a
# scanned number. A code belongs to one variant, or to the product itself when
# it has no variants. Codes are compared without case: a scanner attached to a
# keyboard with Caps Lock on types "t00663" for a label that says "T00663".
class ProductBarcodeService
  class Error < StandardError; end

  MAX_LENGTH = 200
  AUTO_CODE = /\APRD-\d+(-\d+)?\z/i

  class << self
    def normalize(code)
      code.to_s.scrub('').gsub(/[[:cntrl:]]/, '').strip
    end

    # => [product, variant]; variant is nil for a product-level code.
    def find(code)
      codes = equivalent_codes(normalize(code))
      return if codes.empty?

      variant = ProductVariant.includes(:product).where('LOWER(barcode) IN (?)', codes).first
      return [variant.product, variant] if variant

      product = Product.where('LOWER(barcode) IN (?)', codes).first
      [product, nil] if product
    end

    def auto_code(product, variant = nil)
      ["PRD-#{product.id.to_s.rjust(6, '0')}", variant&.id].compact.join('-')
    end

    # A blank code removes the mapping.
    def assign!(product:, code:, variant: nil)
      code = normalize(code).presence
      validate!(code, product, variant) if code

      # update_columns: older products can fail unrelated validations (GST,
      # discount), which must not stop a label from being mapped.
      (variant || product).update_columns(barcode: code, updated_at: Time.current)
      Rails.cache.delete('admin_qr_codes/all_products')
      MobileApiCache.bust_products!
      code
    rescue ActiveRecord::RecordNotUnique
      raise Error, "#{code} is already used by another product."
    end

    private

    def validate!(code, product, variant)
      raise Error, "The code is too long (maximum #{MAX_LENGTH} characters)." if code.length > MAX_LENGTH

      owner_product, owner_variant = find(code)
      if owner_product && [owner_product.id, owner_variant&.id] != [product.id, variant&.id]
        name = [owner_product.name, owner_variant&.label].compact.join(' - ')
        raise Error, "#{code} is already used by #{name}."
      end

      # New products are given PRD-<id> automatically, so a hand-typed one
      # could collide with a product that does not exist yet.
      if code.match?(AUTO_CODE) && !code.casecmp?(auto_code(product, variant))
        raise Error, 'Codes starting with PRD- are reserved. Use Generate instead.'
      end
    end

    # The same retail label reads as 12 digits (UPC-A) on some scanners and as
    # 13 digits with a leading zero (EAN-13) on others.
    def equivalent_codes(code)
      return [] if code.blank?

      codes = [code.downcase]
      codes << "0#{code}" if code.match?(/\A\d{12}\z/)
      codes << code[1..] if code.match?(/\A0\d{12}\z/)
      codes
    end
  end
end
