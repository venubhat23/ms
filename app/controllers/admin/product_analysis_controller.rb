# Admin > Product Analysis: how products are selling over a recent window
# (today / 7 / 14 / 30 / 90 days) compared with the window just before it.
#
# Everything comes from 5 read-only aggregate queries (item sales per product
# per day, orders per day, distinct customers, orders by weekday x hour,
# product catalogue + stock)
# and is shaped in Ruby. Results are cached in-process for CACHE_TTL so
# switching ranges back and forth is cheap.
#
# "Sales" = booking_items.total (falls back to quantity * price) on bookings
# that are not draft / cancelled / returned. Profit only counts lines whose
# buying price is known (see UNIT_COST_SQL); the rest is reported separately.
class Admin::ProductAnalysisController < Admin::ApplicationController
  RANGES = {
    "today" => ["Today", 1],
    "7d" => ["Last 7 days", 7],
    "14d" => ["Last 14 days", 14],
    "30d" => ["Last 30 days", 30],
    "90d" => ["Last 90 days", 90]
  }.freeze
  DEFAULT_RANGE = "7d".freeze
  EXCLUDED_STATUSES = %w[draft cancelled returned].freeze
  CACHE_TTL = 60.seconds
  CACHE = LocalTtlCache.new
  LOCAL_DATE = "(bookings.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Asia/Kolkata')".freeze
  # Buying price per unit: the ordered size's, else (most older orders were
  # saved without a size) the product's size whose selling price is closest
  # to the price charged, else the product's own buying price. 0 = unknown.
  UNIT_COST_SQL = "COALESCE(NULLIF(pv.buying_price, 0), gv.buying_price, NULLIF(p.buying_price, 0), 0)".freeze

  def index
    @range = RANGES.key?(params[:range]) ? params[:range] : DEFAULT_RANGE
    @range_label, @days = RANGES[@range]
    @to_date = Time.zone.today
    @from_date = @to_date - (@days - 1)
    @prev_to = @from_date - 1
    @prev_from = @prev_to - (@days - 1)
    @data = CACHE.fetch([@range, @to_date], CACHE_TTL) { build_data }
    @generated_at = @data[:generated_at]
  end

  private

  def build_data
    window_start = @prev_from.in_time_zone.beginning_of_day
    window_end = @to_date.in_time_zone.end_of_day
    excluded = EXCLUDED_STATUSES.map { |s| ActiveRecord::Base.connection.quote(s) }.join(",")
    conn = ActiveRecord::Base.connection

    # 1) item sales per product per day (current + previous window)
    item_rows = conn.select_rows(ActiveRecord::Base.sanitize_sql_array([<<~SQL, window_start, window_end]))
      SELECT bi.product_id,
             (#{LOCAL_DATE})::date AS day,
             SUM(COALESCE(bi.quantity, 0)) AS qty,
             SUM(COALESCE(bi.total, COALESCE(bi.quantity, 0) * COALESCE(bi.price, 0))) AS revenue,
             SUM(COALESCE(bi.quantity, 0) * #{UNIT_COST_SQL}) AS cost,
             COUNT(DISTINCT bookings.id) AS orders,
             SUM(CASE WHEN #{UNIT_COST_SQL} > 0
                      THEN COALESCE(bi.total, COALESCE(bi.quantity, 0) * COALESCE(bi.price, 0)) ELSE 0 END) AS costed_revenue
      FROM booking_items bi
      JOIN bookings ON bookings.id = bi.booking_id
      LEFT JOIN products p ON p.id = bi.product_id
      LEFT JOIN product_variants pv ON pv.id = bi.product_variant_id
      LEFT JOIN LATERAL (
        SELECT v.buying_price FROM product_variants v
        WHERE v.product_id = bi.product_id AND v.buying_price > 0
        ORDER BY ABS(v.selling_price - COALESCE(bi.price, 0)), v.id
        LIMIT 1
      ) gv ON bi.product_variant_id IS NULL
      WHERE bookings.created_at BETWEEN ? AND ?
        AND COALESCE(bookings.status, '') NOT IN (#{excluded})
      GROUP BY bi.product_id, day
    SQL

    # 2) orders per day (+ cancellations) for both windows
    order_rows = conn.select_rows(ActiveRecord::Base.sanitize_sql_array([<<~SQL, window_start, window_end]))
      SELECT (#{LOCAL_DATE})::date AS day,
             COUNT(*) FILTER (WHERE COALESCE(status, '') NOT IN (#{excluded})) AS orders,
             COUNT(*) FILTER (WHERE status IN ('cancelled', 'returned')) AS cancelled
      FROM bookings
      WHERE created_at BETWEEN ? AND ?
      GROUP BY day
    SQL

    # 3) distinct customers in each window
    cur_start = @from_date.in_time_zone.beginning_of_day
    customers = conn.select_rows(ActiveRecord::Base.sanitize_sql_array([<<~SQL, cur_start, cur_start, window_start, window_end])).first
      SELECT COUNT(DISTINCT customer_id) FILTER (WHERE created_at >= ?),
             COUNT(DISTINCT customer_id) FILTER (WHERE created_at < ?)
      FROM bookings
      WHERE created_at BETWEEN ? AND ?
        AND COALESCE(status, '') NOT IN (#{excluded})
    SQL

    # 4) busy times in the current window
    heat_rows = conn.select_rows(ActiveRecord::Base.sanitize_sql_array([<<~SQL, cur_start, window_end]))
      SELECT EXTRACT(ISODOW FROM #{LOCAL_DATE})::int, EXTRACT(HOUR FROM #{LOCAL_DATE})::int, COUNT(*)
      FROM bookings
      WHERE created_at BETWEEN ? AND ?
        AND COALESCE(status, '') NOT IN (#{excluded})
      GROUP BY 1, 2
    SQL

    # 5) catalogue + stock
    products = Product.left_joins(:category)
                      .pluck(:id, :name, :status, :category_id, "categories.name", Arel.sql("(#{Product::TOTAL_STOCK_SQL})"))
                      .map { |id, name, status, cat_id, cat_name, stock|
                        [id, { id: id, name: name.to_s.strip, status: status, category_id: cat_id,
                               category: cat_name.to_s.strip.presence || "Uncategorised", stock: stock.to_i }]
                      }.to_h

    shape(item_rows, order_rows, heat_rows, products, customers).merge(generated_at: Time.current)
  end

  def shape(item_rows, order_rows, heat_rows, products, customers)
    cur_days = (@from_date..@to_date).to_a
    prev_days = (@prev_from..@prev_to).to_a
    current = ->(d) { d >= @from_date }

    per_product = Hash.new { |h, k| h[k] = { qty: 0.0, revenue: 0.0, cost: 0.0, costed: 0.0, orders: 0, prev_revenue: 0.0, prev_qty: 0.0, daily: Hash.new(0.0) } }
    daily_rev = Hash.new(0.0)
    daily_qty = Hash.new(0.0)
    daily_cost = Hash.new(0.0)
    daily_costed = Hash.new(0.0)

    item_rows.each do |pid, day, qty, revenue, cost, orders, costed|
      day = day.is_a?(Date) ? day : Date.parse(day.to_s)
      qty = qty.to_f
      revenue = revenue.to_f
      cost = cost.to_f
      costed = costed.to_f
      daily_costed[day] += costed
      daily_rev[day] += revenue
      daily_qty[day] += qty
      daily_cost[day] += cost
      row = per_product[pid.to_i]
      if current.(day)
        row[:qty] += qty
        row[:revenue] += revenue
        row[:cost] += cost
        row[:costed] += costed
        row[:orders] += orders.to_i
        row[:daily][day] += revenue
      else
        row[:prev_revenue] += revenue
        row[:prev_qty] += qty
      end
    end

    daily_orders = Hash.new(0)
    daily_cancel = Hash.new(0)
    cur_customers, prev_customers = customers.map(&:to_i)
    order_rows.each do |day, orders, cancelled|
      day = day.is_a?(Date) ? day : Date.parse(day.to_s)
      daily_orders[day] += orders.to_i
      daily_cancel[day] += cancelled.to_i
    end

    sum = ->(hash, days) { days.sum { |d| hash[d] } }
    revenue = sum.(daily_rev, cur_days)
    prev_revenue = sum.(daily_rev, prev_days)
    cost = sum.(daily_cost, cur_days)
    prev_cost = sum.(daily_cost, prev_days)
    costed = sum.(daily_costed, cur_days)
    prev_costed = sum.(daily_costed, prev_days)
    orders = sum.(daily_orders, cur_days)
    prev_orders = sum.(daily_orders, prev_days)
    units = sum.(daily_qty, cur_days)
    prev_units = sum.(daily_qty, prev_days)
    cancelled = sum.(daily_cancel, cur_days)
    prev_cancelled = sum.(daily_cancel, prev_days)

    table = products.values.map do |p|
      s = per_product[p[:id]]
      avg_daily = s[:qty] / @days
      {
        **p,
        qty: s[:qty], revenue: s[:revenue], cost: s[:cost],
        profit: s[:costed].positive? ? s[:costed] - s[:cost] : nil,
        margin: s[:costed].positive? ? ((s[:costed] - s[:cost]) * 100 / s[:costed]) : nil,
        orders: s[:orders], prev_revenue: s[:prev_revenue],
        change: pct(s[:revenue], s[:prev_revenue]),
        spark: cur_days.map { |d| s[:daily][d].round(2) },
        days_left: avg_daily.positive? ? (p[:stock] / avg_daily) : nil
      }
    end
    # Sold-but-deleted products still count toward totals, so include them too.
    (per_product.keys - products.keys).each do |pid|
      s = per_product[pid]
      next if s[:revenue].zero? && s[:prev_revenue].zero?
      table << { id: pid, name: pid.zero? ? "Items without a product" : "Deleted product ##{pid}", status: "deleted", category: "Uncategorised", stock: 0,
                 qty: s[:qty], revenue: s[:revenue], cost: s[:cost],
                 profit: s[:costed].positive? ? s[:costed] - s[:cost] : nil,
                 margin: s[:costed].positive? ? ((s[:costed] - s[:cost]) * 100 / s[:costed]) : nil,
                 orders: s[:orders], prev_revenue: s[:prev_revenue], change: pct(s[:revenue], s[:prev_revenue]),
                 spark: cur_days.map { |d| s[:daily][d].round(2) }, days_left: nil }
    end
    table.sort_by! { |r| [-r[:revenue], r[:name]] }

    categories = table.group_by { |r| r[:category] }.map { |name, rows|
      { name: name, revenue: rows.sum { |r| r[:revenue] }, qty: rows.sum { |r| r[:qty] }, prev_revenue: rows.sum { |r| r[:prev_revenue] } }
    }.sort_by { |c| -c[:revenue] }

    movers = table.select { |r| r[:revenue].positive? || r[:prev_revenue].positive? }
                  .map { |r| r.slice(:name, :revenue, :prev_revenue).merge(delta: r[:revenue] - r[:prev_revenue]) }
                  .reject { |r| r[:delta].zero? }
    risers = movers.select { |r| r[:delta].positive? }.max_by(5) { |r| r[:delta] }
    fallers = movers.select { |r| r[:delta].negative? }.min_by(5) { |r| r[:delta] }

    heat = Array.new(7) { Array.new(24, 0) }
    heat_rows.each { |dow, hr, n| heat[dow.to_i - 1][hr.to_i] = n.to_i }

    stock_watch = table.select { |r| r[:status] == "active" && r[:days_left] && r[:days_left] < 14 }
                       .sort_by { |r| r[:days_left] }.first(8)
    out_of_stock_selling = table.count { |r| r[:status] == "active" && r[:stock] <= 0 }

    statuses = products.values.group_by { |p| p[:status] }.transform_values(&:size)

    {
      kpis: {
        revenue: revenue, prev_revenue: prev_revenue,
        orders: orders, prev_orders: prev_orders,
        units: units, prev_units: prev_units,
        aov: orders.positive? ? revenue / orders : 0, prev_aov: prev_orders.positive? ? prev_revenue / prev_orders : 0,
        profit: costed - cost, prev_profit: prev_costed - prev_cost,
        margin: costed.positive? ? (costed - cost) * 100 / costed : nil,
        uncosted_revenue: revenue - costed,
        customers: cur_customers, prev_customers: prev_customers,
        cancelled: cancelled, prev_cancelled: prev_cancelled,
        cancel_rate: (orders + cancelled).positive? ? cancelled * 100.0 / (orders + cancelled) : 0,
        products_sold: table.count { |r| r[:qty].positive? },
        active_products: statuses["active"].to_i, inactive_products: statuses["inactive"].to_i, draft_products: statuses["draft"].to_i,
        out_of_stock: out_of_stock_selling
      },
      days: cur_days,
      prev_days: prev_days,
      daily: {
        revenue: cur_days.map { |d| daily_rev[d].round(2) },
        prev_revenue: prev_days.map { |d| daily_rev[d].round(2) },
        orders: cur_days.map { |d| daily_orders[d] },
        prev_orders: prev_days.map { |d| daily_orders[d] },
        units: cur_days.map { |d| daily_qty[d].round(2) },
        profit: cur_days.map { |d| (daily_costed[d] - daily_cost[d]).round(2) }
      },
      table: table,
      categories: categories,
      risers: risers,
      fallers: fallers,
      heat: heat,
      stock_watch: stock_watch
    }
  end

  def pct(now, before)
    return nil if before.to_f.zero?
    ((now - before) * 100.0 / before).round(1)
  end
end
