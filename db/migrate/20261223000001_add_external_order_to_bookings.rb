# Orders booked by other websites through /api/v1/public/bookings: who sent the
# order and their own order id. The unique index stops a retried request from
# booking the same order twice.
class AddExternalOrderToBookings < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def change
    add_column :bookings, :external_partner, :string, if_not_exists: true
    add_column :bookings, :external_order_id, :string, if_not_exists: true
    add_index :bookings, 'LOWER(external_partner), external_order_id',
              unique: true, where: 'external_order_id IS NOT NULL',
              name: 'index_bookings_on_external_order',
              algorithm: :concurrently, if_not_exists: true
  end
end
