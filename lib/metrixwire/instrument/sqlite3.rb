# frozen_string_literal: true

module MetrixWire
  module Instrument
    # Best-effort patch of the `sqlite3` gem (SQLite3::Database#execute).
    # Guarded: skips silently if the gem isn't loaded.
    module Sqlite3
      module_function

      def install
        return unless defined?(::SQLite3::Database)
        return if ::SQLite3::Database.instance_variable_get(:@__metrixwire_patched)

        ::SQLite3::Database.prepend(Patch)
        ::SQLite3::Database.instance_variable_set(:@__metrixwire_patched, true)
      rescue StandardError
        nil
      end

      module Patch
        def execute(*args, &blk)
          sql = args.first
          return super(*args, &blk) if Context.current.nil? || !sql.is_a?(String)

          t0 = MetrixWire.monotonic_ms
          result = super(*args, &blk)
          unless MetrixWire::Instrument::Pg.control_statement?(sql)
            Helpers.add_span("db_query", sql, MetrixWire.monotonic_ms - t0,
                             meta: Helpers.row_count_meta(result))
          end
          result
        rescue StandardError
          super(*args, &blk)
        end
      end
    end
  end
end
