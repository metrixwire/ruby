# frozen_string_literal: true

module MetrixWire
  module Instrument
    # Finds the nearest application caller frame (file.rb:42) for a span, so the
    # dashboard can point at the line that issued a query / HTTP call. Skips the
    # SDK's own frames and common vendor/stdlib paths. Best-effort — returns nil
    # rather than throwing.
    module SourceLocation
      SKIP = %r{/metrixwire/|/gems/|/ruby/\d|/lib/ruby/|<internal:}.freeze

      module_function

      def nearest
        return nil unless MetrixWire.capture_source?

        caller_locations(2, 40)&.each do |loc|
          path = loc.absolute_path || loc.path
          next if path.nil?
          next if SKIP.match?(path)

          return "#{File.basename(path)}:#{loc.lineno}"
        end
        nil
      rescue StandardError
        nil
      end
    end
  end
end
