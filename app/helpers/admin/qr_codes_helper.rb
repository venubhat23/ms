module Admin::QrCodesHelper
  # The SVG depends only on the code, so it is cached for good. viewbox lets
  # CSS resize it; without it a smaller size crops the code.
  def label_qr_svg(code)
    Rails.cache.fetch("label_qr_svg/#{code}") do
      RQRCode::QRCode.new(code).as_svg(viewbox: true, use_path: true, module_size: 4)
    end.html_safe
  end
end
