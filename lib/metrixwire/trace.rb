# frozen_string_literal: true

require "time"

module MetrixWire
  # One request / unit of work. Holds its spans and trace-level meta. Serialized
  # to the exact ingest wire shape. Nothing here is part of the public API.
  class Trace
    attr_accessor :route, :method, :status, :meta
    attr_reader :spans, :started_mono, :started_at

    # @param started_mono [Float] monotonic clock at open (for duration)
    def initialize(route:, method:, started_at: nil, started_mono: nil)
      @route = route
      @method = method
      @started_mono = started_mono || MetrixWire.monotonic_ms
      @started_at = started_at || MetrixWire.iso8601(Time.now)
      @status = "success"
      @spans = []
      @meta = {}
      @duration_ms = nil
    end

    def add_span(span)
      @spans << span
    end

    def set_meta(key, value)
      @meta[key] = value
    end

    # Attach an exception to this trace and flag it as an error. Never throws.
    def capture_exception(err)
      @meta[:exception] = MetrixWire.exception_meta(err)
      @status = "error"
    rescue StandardError
      # instrumentation must never throw
    end

    def duration_ms
      @duration_ms ||= [(MetrixWire.monotonic_ms - @started_mono), 0].max.round
    end

    # Freeze the duration at the moment the trace closes.
    def finalize_duration!
      @duration_ms = [(MetrixWire.monotonic_ms - @started_mono), 0].max.round
    end

    def to_h
      out = {
        route: @route,
        method: @method,
        startedAt: @started_at,
        durationMs: duration_ms,
        status: @status,
        spans: @spans.map(&:to_h)
      }
      out[:meta] = @meta if @meta && !@meta.empty?
      out
    end
  end
end
