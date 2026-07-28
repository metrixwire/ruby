# frozen_string_literal: true

module MetrixWire
  # A single unit of work within a trace (db_query | http_call | custom).
  # Users never build these by hand — instrumentation creates them.
  class Span
    attr_reader :type, :description, :started_at, :duration_ms, :source_location, :meta

    # @param type [String] "db_query" | "http_call" | "custom"
    # @param started_at [String] ISO8601
    # @param meta [Hash, nil] optional signal (e.g. { rowCount: }, { statusCode: })
    def initialize(type:, description:, started_at:, duration_ms:, source_location: nil, meta: nil)
      @type = type
      @description = description
      @started_at = started_at
      @duration_ms = duration_ms
      @source_location = source_location
      @meta = meta
    end

    def to_h
      out = {
        type: @type,
        description: @description,
        startedAt: @started_at,
        durationMs: @duration_ms
      }
      out[:sourceLocation] = @source_location if @source_location
      out[:meta] = @meta if @meta && !@meta.empty?
      out
    end
  end
end
