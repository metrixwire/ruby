# frozen_string_literal: true

require "net/http"

module MetrixWire
  module Instrument
    # Patches Net::HTTP#request so outbound HTTP calls become http_call spans
    # with the response status code. Covers Net::HTTP directly and libraries
    # built on it. Skips requests to the MetrixWire ingest endpoint itself so we
    # never trace our own telemetry.
    module NetHttp
      module_function

      def install
        return if ::Net::HTTP.instance_variable_get(:@__metrixwire_patched)

        ::Net::HTTP.prepend(Patch)
        ::Net::HTTP.instance_variable_set(:@__metrixwire_patched, true)
      rescue StandardError
        nil
      end

      module Patch
        def request(req, body = nil, &block)
          return super if Context.current.nil?

          desc = MetrixWire::Instrument::NetHttp.describe(self, req)
          if desc.nil? || MetrixWire::Instrument::NetHttp.own_endpoint?(desc)
            return super
          end

          t0 = MetrixWire.monotonic_ms
          resp = super
          status = begin
            resp.respond_to?(:code) ? resp.code.to_i : nil
          rescue StandardError
            nil
          end
          Helpers.add_span("http_call", desc, MetrixWire.monotonic_ms - t0,
                           meta: (status ? { statusCode: status } : nil))
          resp
        rescue StandardError => e
          raise e
        end
      end

      # Build "GET https://host/path" from the connection + request objects.
      def describe(http, req)
        method = req.respond_to?(:method) ? req.method : "GET"
        scheme = http.respond_to?(:use_ssl?) && http.use_ssl? ? "https" : "http"
        host = http.respond_to?(:address) ? http.address : nil
        port = http.respond_to?(:port) ? http.port : nil
        return nil if host.nil?

        path = req.respond_to?(:path) ? req.path.to_s.split("?").first : "/"
        hostport = default_port?(scheme, port) ? host : "#{host}:#{port}"
        "#{method} #{scheme}://#{hostport}#{path}"
      rescue StandardError
        nil
      end

      def default_port?(scheme, port)
        (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
      rescue StandardError
        true
      end

      def own_endpoint?(desc)
        ep = MetrixWire.endpoint
        return false if ep.nil? || ep.empty?

        host = URI.parse(ep).host
        host && desc.include?("//#{host}") || (host && desc.include?("//#{host}:"))
      rescue StandardError
        false
      end
    end
  end
end
