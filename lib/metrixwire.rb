# frozen_string_literal: true

require "time"
require "securerandom"

require_relative "metrixwire/version"
require_relative "metrixwire/config"
require_relative "metrixwire/visitor"
require_relative "metrixwire/span"
require_relative "metrixwire/trace"
require_relative "metrixwire/context"
require_relative "metrixwire/transport"
require_relative "metrixwire/rack"
require_relative "metrixwire/instrument/source_location"
require_relative "metrixwire/instrument/helpers"
require_relative "metrixwire/instrument/pg"
require_relative "metrixwire/instrument/mysql2"
require_relative "metrixwire/instrument/sqlite3"
require_relative "metrixwire/instrument/net_http"
require_relative "metrixwire/instrument/redis"
require_relative "metrixwire/instrument/rack_builder"
require_relative "metrixwire/instrument/active_support"

# Zero-config APM SDK for Ruby. Call {MetrixWire.init} once (or, in Rails, just
# add the gem + set METRIXWIRE_KEY and it's fully automatic). Every HTTP request
# becomes a trace and every DB query / outbound HTTP call / cache op within it
# becomes a span. There is no manual span API and no middleware to wire up.
#
# Non-blocking: traces are batched on a background thread with a short send
# timeout, and ALL transport errors are swallowed — instrumentation must never
# throw into or block the host application.
module MetrixWire
  class << self
    # Initialize the SDK. Args fall back to ENV: METRIXWIRE_KEY,
    # METRIXWIRE_ENDPOINT, METRIXWIRE_ENABLED. Idempotent — a second call is a
    # no-op. Auto-installs every instrumentation whose library is present.
    def init(opts = {})
      return if @config # already initialised

      @config = Config.new(opts || {})
      @transport = Transport.new(@config)

      warn("[metrixwire] no apiKey provided — SDK disabled.") if @config.api_key.empty? && !opts_disabled?(opts)

      if @config.enabled
        @transport.start
        install_all
      end
      nil
    rescue StandardError => e
      # init itself must never break the host app.
      begin
        warn("[metrixwire] init failed: #{e.message}")
      rescue StandardError
        nil
      end
      nil
    end

    def initialized?
      !@config.nil?
    end

    def enabled?
      @config ? @config.enabled : false
    end

    def capture_source?
      @config ? @config.capture_source : true
    end

    def capture_visitor?
      @config ? @config.capture_visitor : true
    end

    def endpoint
      @config ? @config.endpoint : nil
    end

    # Enqueue a finished trace for delivery. Internal — used by instrumentation.
    def enqueue(trace)
      @transport&.enqueue(trace)
    end

    # Manually flush the queue (e.g. before a short-lived process exits).
    def flush
      @transport&.flush_sync
    end

    # Escape hatch mirroring Node/PHP: attach an exception to the active trace
    # for frameworks the SDK can't hook automatically. NOT a manual span API.
    def capture_exception(err)
      trace = Context.current
      trace&.capture_exception(err)
      nil
    rescue StandardError
      nil
    end

    # ── shared utilities used across the SDK ──────────────────────────────────

    # Monotonic milliseconds — safe for measuring durations (never goes back).
    def monotonic_ms
      Process.clock_gettime(Process::CLOCK_MONOTONIC) * 1000.0
    end

    # ISO8601 UTC with millisecond precision, e.g. "2026-07-14T10:00:00.000Z".
    def iso8601(time)
      time.utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ")
    rescue StandardError
      Time.now.utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ")
    end

    # Build the ExceptionMeta hash from an arbitrary error. Keeps the top ~8
    # backtrace frames — enough to fingerprint and guide a fix.
    def exception_meta(err)
      return nil if err.nil?

      {
        type: err.class.name.to_s,
        message: err.respond_to?(:message) ? err.message.to_s : err.to_s,
        stack: (err.respond_to?(:backtrace) && err.backtrace ? err.backtrace.first(8).join("\n") : nil)
      }.compact
    rescue StandardError
      nil
    end

    # Current process RSS in KB (best-effort, portable-ish). Used to compute a
    # per-request memory delta for the memory_spike detector.
    def rss_kb
      # Linux: read RSS pages straight from /proc (no fork, fast).
      if File.readable?("/proc/self/statm")
        status = File.read("/proc/self/statm")
        pages = status.split[1].to_i
        return pages * (page_size / 1024)
      end
      # macOS / BSD: shell out to ps (cheap, once per request boundary).
      out = `ps -o rss= -p #{Process.pid} 2>/dev/null`.to_s.strip
      out.empty? ? nil : out.to_i
    rescue StandardError
      nil
    end

    # Memory delta in MB since `start_kb`. Returns 0 when unavailable.
    def memory_delta_mb(start_kb)
      return 0 if start_kb.nil?

      now = rss_kb
      return 0 if now.nil?

      ((now - start_kb) / 1024.0).round
    rescue StandardError
      0
    end

    private

    def page_size
      @page_size ||= (`getconf PAGESIZE 2>/dev/null`.to_s.strip.to_i.nonzero? || 4096)
    rescue StandardError
      4096
    end

    def opts_disabled?(opts)
      opts.is_a?(Hash) && opts.key?(:enabled) && !opts[:enabled]
    end

    # Auto-detect and patch everything present. Each guarded internally so a
    # missing library / const is skipped silently.
    def install_all
      Instrument::NetHttp.install
      Instrument::Pg.install
      Instrument::Mysql2.install
      Instrument::Sqlite3.install
      Instrument::Redis.install
      # Non-Rails Rack apps (Sinatra / bare Rack) get the middleware auto-inserted.
      Instrument::RackBuilder.install
      # Rails path (if we were init'd manually inside Rails without the Railtie).
      Instrument::ActiveSupportSubscriber.install if defined?(::ActiveSupport::Notifications)
    rescue StandardError
      nil
    end
  end
end

# Load the Railtie only inside a Rails app so Rails is fully automatic.
if defined?(::Rails::Railtie)
  begin
    require_relative "metrixwire/railtie"
  rescue StandardError
    nil
  end
end
