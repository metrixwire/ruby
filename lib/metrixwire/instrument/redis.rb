# frozen_string_literal: true

module MetrixWire
  module Instrument
    # Best-effort patch of the `redis` gem → cache custom spans. The redis gem
    # funnels commands through the client's `call`/`call_v`, so we time those and
    # tag them meta.kind='cache' with `hit` known for GET-style reads. Guarded:
    # skips silently if the gem/const isn't present.
    module Redis
      READS = %w[get mget hget hmget hgetall exists].freeze

      module_function

      def install
        target = redis_client_class
        return if target.nil?
        return if target.instance_variable_get(:@__metrixwire_patched)

        target.prepend(Patch)
        target.instance_variable_set(:@__metrixwire_patched, true)
      rescue StandardError
        nil
      end

      # redis-rb >= 5 uses RedisClient; older versions ship Redis::Client.
      def redis_client_class
        if defined?(::RedisClient) && ::RedisClient.method_defined?(:call)
          ::RedisClient
        elsif defined?(::Redis::Client) && ::Redis::Client.method_defined?(:call)
          ::Redis::Client
        end
      rescue StandardError
        nil
      end

      module Patch
        def call(command, *rest, &blk)
          return super if Context.current.nil?

          op = MetrixWire::Instrument::Redis.command_name(command)
          t0 = MetrixWire.monotonic_ms
          result = super
          MetrixWire::Instrument::Redis.record(op, MetrixWire.monotonic_ms - t0, result)
          result
        rescue StandardError
          super
        end
      end

      def command_name(command)
        c = command.is_a?(Array) ? command.first : command
        c.to_s.downcase
      rescue StandardError
        "cmd"
      end

      def record(op, duration_ms, result)
        meta = { kind: "cache", op: op }
        meta[:hit] = !result.nil? if READS.include?(op)
        Helpers.add_span("custom", "cache #{op}", duration_ms, meta: meta, source_location: nil)
      rescue StandardError
        nil
      end
    end
  end
end
