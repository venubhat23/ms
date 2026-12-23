# The DB is remote (Render, Ohio) — establishing a fresh Postgres connection
# (TCP + TLS + auth round trips) costs ~1.5-2.5s from here, on top of the
# ~200-400ms every query pays just for network RTT. Rails opens pool
# connections lazily on first use, so whichever request happens to be the
# first to need the Nth pooled connection eats that ~2s tax on its own
# critical path — this is what produced the 3.7s "Booking Load" spike in
# production logs even though the query itself runs in <1ms server-side.
#
# Opening every configured pool's connections once, up front at boot,
# moves that cost out of request latency entirely: by the time the first
# request arrives, every connection the pool can hand out has already paid
# its connection-establishment cost and is just sitting there idle, ready
# to reuse.
#
# Runs in a detached background thread (doesn't block `rails server` from
# accepting connections) and only runs under `rails server` (not
# console/rake/tests, which don't serve concurrent requests and don't
# benefit from a pre-filled pool).
#
# Deliberately fires one checkout per pool slot *simultaneously*, all at
# once, rather than a handful at a time: ConnectionPool#checkout only
# creates a genuinely new connection when no idle one is available, so
# anything short of `pool.size` connections being checked out at the same
# instant just has later checkouts reuse the few connections opened by the
# first batch — leaving most of the pool cold. All-at-once was measured to
# make each individual handshake slower under the contention (~4.3s ->
# ~6.3s as more piled on), but that's a one-time background cost, not
# something any request waits on, and it's the only way to actually end up
# with `pool.size` distinct warm connections sitting in the pool.
#
# Boot isn't the only time a connection goes cold, though: the network path
# to a remote DB also drops connections that just sit idle for a while
# (minutes, not hours — an admin dashboard checked once an hour will hit
# this on every visit). So beyond the one-time boot warm-up, the same
# routine is re-run on a timer for as long as the server is up, to catch
# connections that went idle long enough to be dropped and silently bring
# them back before a real request needs them.
if defined?(Rails::Server)
  warm_db_connection_pools = lambda do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    pools = ActiveRecord::Base.connection_handler.connection_pools
    results = pools.map do |pool|
      result = DbRouteKeeper.sweep(pool)
      Rails.logger.warn("[warm_db_connections] #{pool.db_config.name}: #{result[:slow]} slow connection(s), #{result[:fixed]} moved to a fast route") if result[:slow].positive?
      result
    rescue => e
      Rails.logger.warn("[warm_db_connections] failed to warm #{pool.db_config.name}: #{e.class}: #{e.message}")
      nil
    end

    elapsed_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    Rails.logger.info("[warm_db_connections] warmed #{results.compact.sum { |r| r[:checked] }} connections across #{pools.size} pool(s) in #{elapsed_ms}ms")
  end

  # First hit of a page after a deploy also compiles its template and fills
  # the caches behind it (~0.3-0.6s on the home page). Request the public entry
  # pages once, in-process, so no visitor pays for that. The user agent matches
  # TracksPageViews::BOT_UA, so these never count as visits.
  warm_public_pages = lambda do
    %w[/ /customer/login /users/sign_in].each do |path|
      env = Rack::MockRequest.env_for("https://localhost#{path}", "HTTP_USER_AGENT" => "warmup-monitor", "REMOTE_ADDR" => "127.0.0.1")
      _status, _headers, body = Rails.application.call(env)
      body.close if body.respond_to?(:close)
    rescue => e
      Rails.logger.warn("[warm_public_pages] #{path}: #{e.class}: #{e.message}")
    end
  end

  # Drawing a QR code takes ~5ms, so the first label page after a deploy would
  # spend ~0.3s on them.
  warm_label_qr_codes = lambda do
    Rails.application.executor.wrap do
      codes = Product.active.where.not(barcode: [nil, '']).pluck(:barcode) + ProductVariant.where.not(barcode: [nil, '']).pluck(:barcode)
      codes.uniq.first(500).each { |code| ApplicationController.helpers.label_qr_svg(code) }
    end
  rescue => e
    Rails.logger.warn("[warm_label_qr_codes] #{e.class}: #{e.message}")
  end

  keep_home_page_warm = lambda do
    Rails.application.executor.wrap { HomeController.warm_payload }
  rescue => e
    Rails.logger.warn("[keep_home_page_warm] #{e.class}: #{e.message}")
  end

  Rails.application.config.after_initialize do
    Thread.new do
      warm_db_connection_pools.call
      warm_public_pages.call
      warm_label_qr_codes.call
    end

    # Re-warm well inside whatever idle window drops a connection, so the
    # pool never gets the chance to go fully cold between requests on a
    # quiet admin app. Tightened from 3min to 90s after production requests
    # kept eating the ~1.5-2.5s reconnect tax mid-request, implying the
    # network path was dropping idle connections faster than the old interval
    # re-warmed them.
    Concurrent::TimerTask.new(execution_interval: 90.seconds, timeout_interval: 30) do
      warm_db_connection_pools.call
      keep_home_page_warm.call
    end.execute
  end
end
