# frozen_string_literal: true

module MetrixWire
  # Immutable-ish config holder. Built once by {MetrixWire.init} from explicit
  # options with ENV fallbacks. Nothing here throws — bad input degrades to a
  # sensible default so instrumentation never breaks the host app.
  class Config
    DEFAULT_ENDPOINT = "https://metrixwire.com/ingest"
    DEFAULT_FLUSH_INTERVAL_MS = 5000
    DEFAULT_TIMEOUT_MS = 3000
    DEFAULT_MAX_BATCH = 20

    attr_reader :api_key, :endpoint, :flush_interval_ms, :enabled,
                :timeout_ms, :max_batch, :capture_source, :environment, :capture_visitor

    def initialize(opts = {})
      @api_key = to_s(opts.fetch(:api_key, env("METRIXWIRE_KEY")))
      @endpoint = normalize_endpoint(opts.fetch(:endpoint, env("METRIXWIRE_ENDPOINT")) || DEFAULT_ENDPOINT)
      @flush_interval_ms = to_i(opts[:flush_interval_ms], DEFAULT_FLUSH_INTERVAL_MS)
      @timeout_ms = to_i(opts[:timeout_ms], DEFAULT_TIMEOUT_MS)
      @max_batch = to_i(opts[:max_batch], DEFAULT_MAX_BATCH)
      @capture_source = opts.fetch(:capture_source, true) ? true : false
      # Free-form label for where this app runs (production, staging, ...).
      @environment = to_s(opts.fetch(:environment, env("METRIXWIRE_ENVIRONMENT"))).strip[0, 64]
      @capture_visitor = opts.key?(:capture_visitor) ? (opts[:capture_visitor] ? true : false) : !%w[off false 0 no].include?(to_s(env("METRIXWIRE_VISITOR")).strip.downcase)

      enabled = opts.key?(:enabled) ? opts[:enabled] : env_enabled
      # No key ⇒ disabled mode (never throw). Matches Node/PHP behavior.
      @enabled = (enabled ? true : false) && !@api_key.empty?
    end

    # Accept a base URL too: append /ingest when missing.
    def normalize_endpoint(url)
      url = to_s(url)
      url = DEFAULT_ENDPOINT if url.empty?
      url = url.sub(%r{/+\z}, "")
      url = "#{url}/ingest" unless url.end_with?("/ingest")
      url
    rescue StandardError
      DEFAULT_ENDPOINT
    end

    private

    def env(key)
      v = ENV[key]
      v.nil? || v.empty? ? nil : v
    end

    def env_enabled
      raw = ENV["METRIXWIRE_ENABLED"]
      return true if raw.nil? || raw.empty?

      !%w[false 0 no off].include?(raw.strip.downcase)
    end

    def to_s(v)
      v.nil? ? "" : v.to_s
    end

    def to_i(v, default)
      return default if v.nil?

      i = Integer(v.to_s, exception: false)
      i.nil? || i <= 0 ? default : i
    rescue StandardError
      default
    end
  end
end
