# frozen_string_literal: true

module MetrixWire
  module Instrument
    # Subscribes to ActiveSupport::Notifications for the idiomatic, reliable
    # Rails path: SQL queries, controller actions (route refinement + errors),
    # and cache reads/writes. Each subscriber is guarded and never throws.
    module ActiveSupportSubscriber
      SCHEMA_SQL = /\A\s*(BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE|SET|SHOW|PRAGMA)\b/i.freeze

      module_function

      def install
        return unless defined?(::ActiveSupport::Notifications)
        return if @installed

        subscribe_sql
        subscribe_process_action
        subscribe_cache
        subscribe_transaction
        @installed = true
      rescue StandardError
        nil
      end

      # db_query spans from sql.active_record. rowCount from the result payload
      # when ActiveRecord exposes it.
      def subscribe_sql
        ::ActiveSupport::Notifications.subscribe("sql.active_record") do |*args|
          begin
            trace = Context.current
            next if trace.nil?

            event = event_of(args)
            payload = event.payload
            name = payload[:name].to_s
            sql = payload[:sql].to_s
            # Skip schema/transaction control + AR's own housekeeping queries.
            next if sql.empty? || SCHEMA_SQL.match?(sql)
            next if name == "SCHEMA" || name == "TRANSACTION"

            meta = row_count_from_payload(payload)
            Helpers.add_span("db_query", sql, event.duration, meta: meta, source_location: nil)
          rescue StandardError
            nil
          end
        end
      end

      # Refine the route to controller#action, capture 5xx + exceptions.
      def subscribe_process_action
        ::ActiveSupport::Notifications.subscribe("process_action.action_controller") do |*args|
          begin
            trace = Context.current
            next if trace.nil?

            payload = event_of(args).payload
            controller = payload[:controller]
            action = payload[:action]
            method = payload[:method] || trace.method
            if controller && action
              trace.route = "#{method} #{controller}##{action}"
            end

            status = payload[:status].to_i
            trace.status = "error" if status >= 500

            if (ex = payload[:exception_object])
              # Rails rescues it and renders the error page (ShowExceptions),
              # so it is a caught exception rather than one that escaped.
              trace.capture_exception(ex)
              exc = trace.meta[:exception]
              exc[:handled] = true if exc.is_a?(Hash)
            elsif (ex_arr = payload[:exception])
              # [class_name, message]
              trace.set_meta(:exception, {
                type: ex_arr[0].to_s,
                message: ex_arr[1].to_s
              })
              trace.status = "error"
            end
          rescue StandardError
            nil
          end
        end
      end

      # Cache reads/writes → custom cache spans. hit is known for cache_read.
      def subscribe_cache
        ::ActiveSupport::Notifications.subscribe(/\Acache_(read|fetch_hit|write|delete)\.active_support\z/) do |*args|
          begin
            trace = Context.current
            next if trace.nil?

            event = event_of(args)
            name = event.name.to_s
            payload = event.payload
            op, hit = cache_op(name, payload)
            meta = { kind: "cache", op: op }
            meta[:hit] = hit unless hit.nil?
            Helpers.add_span("custom", "cache #{op}", event.duration, meta: meta, source_location: nil)
          rescue StandardError
            nil
          end
        end
      end

      # ActiveRecord transaction notifications (Rails 7.2+) → transaction spans.
      def subscribe_transaction
        ::ActiveSupport::Notifications.subscribe("transaction.active_record") do |*args|
          begin
            trace = Context.current
            next if trace.nil?

            event = event_of(args)
            Helpers.add_span("custom", "DB transaction", event.duration,
                             meta: { kind: "transaction" }, source_location: nil)
          rescue StandardError
            nil
          end
        end
      rescue StandardError
        nil
      end

      def cache_op(name, payload)
        case name
        when "cache_read.active_support"
          ["read", payload.key?(:hit) ? (payload[:hit] ? true : false) : nil]
        when "cache_fetch_hit.active_support"
          ["read", true]
        when "cache_write.active_support"
          ["write", nil]
        when "cache_delete.active_support"
          ["delete", nil]
        else
          [name.split(".").first.sub("cache_", ""), nil]
        end
      end

      def row_count_from_payload(payload)
        row_count = payload[:row_count]
        return { rowCount: row_count.to_i } if row_count

        result = payload[:result]
        n = Helpers.extract_row_count(result)
        n.nil? ? nil : { rowCount: n }
      rescue StandardError
        nil
      end

      # Build an ActiveSupport::Notifications::Event from the raw subscribe args.
      def event_of(args)
        ::ActiveSupport::Notifications::Event.new(*args)
      end
    end
  end
end
