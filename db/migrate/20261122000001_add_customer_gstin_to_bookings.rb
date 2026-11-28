# Buyer's GSTIN, required on admin B2B bookings and printed on the invoice.
class AddCustomerGstinToBookings < ActiveRecord::Migration[8.0]
  def change
    add_column :bookings, :customer_gstin, :string
  end
end
