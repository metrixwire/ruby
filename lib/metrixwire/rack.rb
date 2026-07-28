# frozen_string_literal: true

module MetrixWire
  # Rack middleware — opens exactly one trace per incoming request, runs the app
  # inside that trace's context, and enqueues the finished trace. Works for
  # Sinatra, bare Rack, Rails (inserted via the Railtie) and anything else Rack.
  #
  # It is intentionally defensive at every step: a failure in instrumentation
  # must never change the response the app returns.
  class Rack
    def initialize(app)
      @app = app
    end

    def call(env)
      return @app.call(env) unless MetrixWire.enabled?

      method = env["REQUEST_METHOD"] || "GET"
      route = "#{method} #{derive_path(env)}"
      trace = Trace.new(route: route, method: method)
      start_heap = MetrixWire.rss_kb

      status, headers, body = nil
      Context.with(trace) do
        begin
          status, headers, body = @app.call(env)
        rescue Exception => e # rubocop:disable Lint/RescueException
          trace.capture_exception(e)
          finish(trace, 500, nil, start_heap)
          raise
        end

        # Refine the route from the framework's matched pattern if available
        # (Sinatra exposes sinatra.route; Rails sets it via notifications).
        refine_route(trace, env)
        finish(trace, status, headers, start_heap)
      end

      [status, headers, body]
    rescue Exception # rubocop:disable Lint/RescueException
      # If we've already opened a trace it was handled above; re-raise so the
      # host app's own error handling runs unchanged.
      raise
    end

    private

    def finish(trace, status, headers, start_heap)
      code = status.to_i
      trace.status = "error" if code >= 500
      trace.finalize_duration!

      mem = MetrixWire.memory_delta_mb(start_heap)
      trace.set_meta(:memoryMb, mem) if mem && mem > 0

      bytes = response_bytes(headers)
      trace.set_meta(:responseBytes, bytes) if bytes && bytes > 0

      MetrixWire.enqueue(trace)
    rescue StandardError
      # never let instrumentation break the response
    end

    def derive_path(env)
      path = env["PATH_INFO"]
      path = "/" if path.nil? || path.empty?
      path
    rescue StandardError
      "/"
    end

    # Prefer a matched route pattern (stable across ids) over the raw path.
    def refine_route(trace, env)
      matched = env["sinatra.route"] # e.g. "GET /users/:id"
      trace.route = matched if matched.is_a?(String) && !matched.empty?
    rescue StandardError
      nil
    end

    def response_bytes(headers)
      return nil unless headers

      len = headers["Content-Length"] || headers["content-length"]
      len ? len.to_i : nil
    rescue StandardError
      nil
    end
  end
end
