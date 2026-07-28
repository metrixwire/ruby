# frozen_string_literal: true

module MetrixWire
  module Instrument
    # Auto-inserts {MetrixWire::Rack} into any Rack app that isn't Rails, by
    # patching Rack::Builder#to_app to wrap the built app once. This is what
    # makes Sinatra / bare Rack "zero-wiring": the user never adds `use`.
    #
    # Rails is handled by the Railtie instead (this patch skips when Rails is
    # defined so we don't double-wrap).
    module RackBuilder
      module_function

      def install
        return unless defined?(::Rack::Builder)
        return if ::Rack::Builder.instance_variable_get(:@__metrixwire_patched)

        ::Rack::Builder.prepend(Patch)
        ::Rack::Builder.instance_variable_set(:@__metrixwire_patched, true)
      rescue StandardError
        nil
      end

      module Patch
        def to_app
          app = super
          return app if app.nil?
          return app if defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application

          # Wrap once. Marking the built app prevents re-wrapping if to_app runs
          # more than once (e.g. nested builders).
          return app if app.instance_variable_get(:@__metrixwire_wrapped)

          wrapped = MetrixWire::Rack.new(app)
          wrapped.instance_variable_set(:@__metrixwire_wrapped, true)
          wrapped
        rescue StandardError
          super
        end
      end
    end
  end
end
