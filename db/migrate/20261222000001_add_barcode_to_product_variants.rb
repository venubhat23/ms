# Each pack size (250 GM, 500 GM...) carries its own printed label, so the code
# has to live on the variant. Products without variants keep products.barcode.
class AddBarcodeToProductVariants < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def change
    add_column :product_variants, :barcode, :string, if_not_exists: true
    add_index :product_variants, 'LOWER(barcode)',
              unique: true, where: 'barcode IS NOT NULL',
              name: 'index_product_variants_on_lower_barcode',
              algorithm: :concurrently, if_not_exists: true
  end
end
