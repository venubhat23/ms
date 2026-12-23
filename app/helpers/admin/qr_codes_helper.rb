module Admin::QrCodesHelper
  # Drawn once per code, then kept in this process: Rails.cache is a database
  # table, so reading it for every label cost one query each.
  QR_SVGS = Concurrent::Map.new
  QR_SVGS_LIMIT = 2000

  # viewbox lets CSS resize it; without it a smaller size crops the code.
  def label_qr_svg(code)
    QR_SVGS.clear if QR_SVGS.size > QR_SVGS_LIMIT
    QR_SVGS.compute_if_absent(code) do
      RQRCode::QRCode.new(code).as_svg(viewbox: true, use_path: true, module_size: 4).html_safe
    end
  end
end
