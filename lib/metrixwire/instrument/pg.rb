# frozen_string_literal: true

module MetrixWire
  module Instrument
    # Patches the `pg` gem (PG::Connection) so raw queries outside Rails become
    # db_query spans with a row count. Guarded: skips silently if `pg` isn't
    # loaded. Also detects BEGIN…COMMIT/ROLLBACK to emit a transaction span.
    module Pg
      module_function

      def install
        return unless defined?(::PG::Connection)
        return if ::PG::Connection.instance_variable_get(:@__metrixwire_patched)

        ::PG::Connection.prepend(Patch)
        ::PG::Connection.instance_variable_set(:@__metrixwire_patched, true)
      rescue StandardError
        nil
      end

      # A per-connection cursor tracking an open transaction's start time.
      module Patch
        %i[exec exec_params async_exec sync_exec query].each do |m|
          define_method(m) do |*args, &blk|
            sql = args.first
            return super(*args, &blk) if Context.current.nil? || !sql.is_a?(String)

            MetrixWire::Instrument::Pg.handle_transaction(self, sql)

            t0 = MetrixWire.monotonic_ms
            result = super(*args, &blk)
            unless MetrixWire::Instrument::Pg.control_statement?(sql)
              Helpers.add_span("db_query", sql, MetrixWire.monotonic_ms - t0,
                               meta: Helpers.row_count_meta(result))
            end
            result
          rescue StandardError
            # If our bookkeeping fails, still run the real query.
            super(*args, &blk)
          end
        end
      end

      # Emit a transaction span on COMMIT/ROLLBACK, timed from the BEGIN.
      def handle_transaction(conn, sql)
        stmt = sql.strip
        if /\A(BEGIN|START\s+TRANSACTION)\b/i.match?(stmt)
          conn.instance_variable_set(:@__metrixwire_tx_start, MetrixWire.monotonic_ms)
        elsif /\A(COMMIT|ROLLBACK)\b/i.match?(stmt)
          started = conn.instance_variable_get(:@__metrixwire_tx_start)
          conn.instance_variable_set(:@__metrixwire_tx_start, nil)
          if started
            Helpers.add_span("custom", "DB transaction", MetrixWire.monotonic_ms - started,
                             meta: { kind: "transaction" })
          end
        end
      rescue StandardError
        nil
      end

      def control_statement?(sql)
        /\A\s*(BEGIN|START\s+TRANSACTION|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)\b/i.match?(sql)
      rescue StandardError
        false
      end
    end
  end
end
