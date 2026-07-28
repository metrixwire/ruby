# frozen_string_literal: true

module MetrixWire
  # Thread/fiber-local "current trace" holder. Every entry point (Rack
  # middleware, ActiveSupport subscribers, DB/HTTP patches) reads the active
  # trace from here so spans attach to the right request. Fiber-local storage
  # (Thread#[]) keeps concurrent requests isolated on threaded servers.
  module Context
    KEY = :__metrixwire_current_trace__

    module_function

    def current
      Thread.current[KEY]
    end

    def current=(trace)
      Thread.current[KEY] = trace
    end

    # Run a block with `trace` as the active trace, restoring the previous one
    # afterwards. Restores even if the block raises.
    def with(trace)
      prev = Thread.current[KEY]
      Thread.current[KEY] = trace
      yield
    ensure
      Thread.current[KEY] = prev
    end

    def clear
      Thread.current[KEY] = nil
    end
  end
end
