# frozen_string_literal: true

require_relative "lib/metrixwire/version"

Gem::Specification.new do |spec|
  spec.name = "metrixwire"
  spec.version = MetrixWire::VERSION
  spec.authors = ["MetrixWire"]
  spec.email = ["support@metrixwire.com"]

  spec.summary = "Zero-config APM SDK for Ruby — Rails, Sinatra & bare Rack."
  spec.description = "Zero-config application performance monitoring for Ruby. " \
                     "Add the gem, set METRIXWIRE_KEY, and every request, database query, " \
                     "outbound HTTP call and cache op is instrumented automatically — no manual " \
                     "spans, no middleware to wire up. Detects N+1 queries, slow endpoints, slow " \
                     "queries and more. Non-blocking: traces are batched off the request path."
  spec.homepage = "https://metrixwire.com"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 2.7"

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => "https://github.com/metrixwire/ruby",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.rb"] + ["README.md"]
  spec.require_paths = ["lib"]

  # Zero runtime dependencies — the core uses only stdlib (net/http, json,
  # thread, time, securerandom). Third-party instrumentation is best-effort.
end
