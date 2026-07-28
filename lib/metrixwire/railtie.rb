# frozen_string_literal: true

module MetrixWire
  # Rails integration. Loaded automatically when the gem is required inside a
  # Rails app (Rails::Railtie is defined). It:
  #   (a) auto-inits the SDK from ENV before initializers run,
  #   (b) inserts the Rack middleware so one trace opens per request,
  #   (c) wires ActiveSupport::Notifications subscribers (SQL, controller, cache).
  # Fully automatic: add the gem + set METRIXWIRE_KEY — no code changes.
  class Railtie < ::Rails::Railtie
    # Init as early as possible so subscribers are attached before requests flow.
    config.before_configuration do
      MetrixWire.init unless MetrixWire.initialized?
    end

    # Insert the Rack middleware at the top of the stack (one trace per request).
    initializer "metrixwire.middleware", before: :load_config_initializers do |app|
      if MetrixWire.enabled?
        begin
          app.config.app_middleware.use MetrixWire::Rack
        rescue StandardError
          nil
        end
      end
    end

    # Attach the notification subscribers once the app has finished booting.
    config.after_initialize do
      if MetrixWire.enabled?
        begin
          MetrixWire::Instrument::ActiveSupportSubscriber.install
        rescue StandardError
          nil
        end
      end
    end
  end
end
