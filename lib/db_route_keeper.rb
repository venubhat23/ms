# The app reaches Postgres through Railway's public proxy, and some connections
# land on a far route: every query on them takes ~340ms instead of ~12ms, for
# as long as the connection lives. Pages then randomly take seconds, depending
# on which pooled connection they get.
#
# .sweep opens the pool's connections, times each one and reconnects the slow
# ones. Run from the keep-warm timer (config/initializers/warm_db_connections.rb),
# never from a request. With the database on Railway's private network nothing is
# ever slow and this only keeps the connections warm.
class DbRouteKeeper
  SLOW = 0.15 # seconds for one round trip
  MAX_TRIES = 3

  class << self
    # Returns { checked:, slow:, fixed: } for the log.
    def sweep(pool)
      # One connection stays free so requests never wait for the sweep.
      count = [pool.size - pool.stat[:busy] - 1, 1].max
      ready = Concurrent::CountDownLatch.new(count)
      timed = Concurrent::CountDownLatch.new(count)
      times = Concurrent::Array.new
      retry_all = Concurrent::AtomicBoolean.new(false)
      one_retry = Concurrent::AtomicBoolean.new(false)
      result = { checked: 0, slow: 0, fixed: 0 }
      lock = Mutex.new

      Array.new(count) do
        Thread.new do
          conn = nil
          begin
            conn = pool.checkout(2)
          rescue ActiveRecord::ActiveRecordError => e
            Rails.logger.warn("[db_route_keeper] #{pool.db_config.name}: #{e.class}: #{e.message}")
          ensure
            ready.count_down
          end

          begin
            # Held until everyone has one, so each thread times a different connection.
            ready.wait(5)
            time = conn && round_trip(conn)
          rescue ActiveRecord::ActiveRecordError => e
            Rails.logger.warn("[db_route_keeper] #{pool.db_config.name}: #{e.class}: #{e.message}")
          ensure
            times << time if time
            timed.count_down
          end

          begin
            next unless time

            fixed = false
            if time > SLOW
              timed.wait(5)
              # When no connection is fast there may be no better route: try
              # with a single one instead of reconnecting everything each time.
              retry_all.make_true if times.min <= SLOW
              fixed = reconnect_until_fast(conn) if retry_all.true? || one_retry.make_true
            end
            lock.synchronize do
              result[:checked] += 1
              result[:slow] += 1 if time > SLOW
              result[:fixed] += 1 if fixed
            end
          rescue ActiveRecord::ActiveRecordError => e
            Rails.logger.warn("[db_route_keeper] #{pool.db_config.name}: #{e.class}: #{e.message}")
          ensure
            pool.checkin(conn) if conn
          end
        end
      end.each(&:join)
      result
    end

    private

    # Best of two, so one network hiccup doesn't count as a slow route.
    def round_trip(conn)
      Array.new(2) do
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        conn.execute("SELECT 1")
        Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      end.min
    end

    def reconnect_until_fast(conn)
      MAX_TRIES.times.any? do
        conn.reconnect!
        round_trip(conn) <= SLOW
      end
    end
  end
end
