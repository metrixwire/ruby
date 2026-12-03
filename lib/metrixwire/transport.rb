# frozen_string_literal: true

require "net/http"
require "json"
require "thread"
require "uri"

module MetrixWire
  # Batches finished traces on an in-memory Queue and flushes them to the ingest
  # endpoint from a background daemon Thread. Every network path is wrapped so a
  # dead or slow MetrixWire API can never crash or block the host app: short
  # timeout, all errors swallowed, sends happen off the request path. A final
  # flush runs at_exit.
  class Transport
    def initialize(config)
      @config = config
      @queue = Queue.new
      @buffer = []
      @mutex = Mutex.new
      @thread = nil
      @stopping = false
      @uri = safe_uri(config.endpoint)
    end

    def start
      return unless @config.enabled
      return if @thread&.alive?

      @thread = Thread.new { run_loop }
      @thread.name = "metrixwire-transport" if @thread.respond_to?(:name=)
      @thread.abort_on_exception = false

      # Last-chance flush on process exit.
      at_exit { flush_sync }
    rescue StandardError
      # never let startup break the host app
    end

    # Enqueue a finished trace. Non-blocking. Flushes immediately once the batch
    # threshold is reached.
    def enqueue(trace)
      return unless @config.enabled

      @queue << trace
      @signal_flush = true if @queue.size >= @config.max_batch
    rescue StandardError
      # swallow — monitoring must never break the app
    end

    # Synchronous flush of everything currently queued. Safe to call anytime.
    def flush_sync
      drain_queue
      batch = nil
      @mutex.synchronize do
        return if @buffer.empty?

        batch = @buffer.slice!(0, @buffer.length)
      end
      send_batch(batch) if batch && !batch.empty?
    rescue StandardError
      # swallow
    end

    private

    def run_loop
      interval = @config.flush_interval_ms / 1000.0
      loop do
        begin
          sleep(interval)
        rescue StandardError
          nil
        end
        flush_sync
      end
    rescue StandardError
      # thread must never die loudly; if it does, we simply stop flushing
    end

    def drain_queue
      until @queue.empty?
        item = begin
          @queue.pop(true)
        rescue ThreadError
          break
        end
        @mutex.synchronize { @buffer << item }
      end
    rescue StandardError
      nil
    end

    def send_batch(batch)
      return if batch.nil? || batch.empty?
      return if @config.api_key.to_s.empty? || @uri.nil?

      payload = { traces: batch.map { |t| t.is_a?(Hash) ? t : t.to_h } }
      payload[:environment] = @config.environment unless @config.environment.to_s.empty?
      body = JSON.generate(payload)

      timeout = @config.timeout_ms / 1000.0
      http = Net::HTTP.new(@uri.host, @uri.port)
      http.use_ssl = (@uri.scheme == "https")
      http.open_timeout = timeout
      http.read_timeout = timeout
      http.write_timeout = timeout if http.respond_to?(:write_timeout=)

      req = Net::HTTP::Post.new(@uri.request_uri)
      req["Content-Type"] = "application/json"
      req["x-api-key"] = @config.api_key
      req.body = body

      http.start { |h| h.request(req) }
    rescue StandardError
      # Swallow everything — instrumentation must never throw into the app.
    end

    def safe_uri(endpoint)
      URI.parse(endpoint)
    rescue StandardError
      nil
    end
  end
end
