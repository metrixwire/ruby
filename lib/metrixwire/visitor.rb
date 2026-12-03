# frozen_string_literal: true

require "uri"

module MetrixWire
  # Who sent a request, as far as the request itself says: client IP, user
  # agent, language, referrer and whatever location / connection hints a CDN or
  # browser attached. Nothing is parsed here — the collector turns this into
  # device, browser, location and network and drops the IP. Collected
  # automatically; METRIXWIRE_VISITOR=off disables it.
  module Visitor
    module_function

    # @param env [Hash] a Rack env
    # @return [Hash, nil]
    def from_rack(env)
      get = ->(name) { env["HTTP_#{name.upcase.tr('-', '_')}"] }
      ip = first(get, "cf-connecting-ip", "true-client-ip", "x-real-ip", "fly-client-ip", "fastly-client-ip", "x-client-ip")&.split(",")&.first&.strip
      ip ||= clip(get.call("x-forwarded-for"))&.split(",")&.first&.strip
      ip ||= env["REMOTE_ADDR"]
      ua = clip(get.call("user-agent"))
      proto = get.call("x-forwarded-proto")
      secure = env["rack.url_scheme"] == "https" ? true : (proto ? proto.split(",").first.strip == "https" : nil)
      version = env["SERVER_PROTOCOL"].to_s.split("/", 2)[1]

      v = {
        ip: clip(ip, 64), ua: ua,
        acceptLanguage: clip(get.call("accept-language"), 200),
        referer: clip(get.call("referer")),
        secure: secure, httpVersion: version,
        dnt: get.call("dnt") == "1" ? true : nil,
        saveData: get.call("save-data") == "on" ? true : nil,
        country: first(get, "cf-ipcountry", "cloudfront-viewer-country", "x-vercel-ip-country", "x-country-code", "x-appengine-country"),
        region: unq(first(get, "cf-region", "cloudfront-viewer-country-region-name", "x-vercel-ip-country-region", "x-appengine-region")),
        city: unq(first(get, "cf-ipcity", "cloudfront-viewer-city", "x-vercel-ip-city", "x-appengine-city")),
        timezone: first(get, "cf-timezone", "cloudfront-viewer-time-zone", "x-vercel-ip-timezone"),
        latitude: num(first(get, "cf-iplatitude", "cloudfront-viewer-latitude", "x-vercel-ip-latitude")),
        longitude: num(first(get, "cf-iplongitude", "cloudfront-viewer-longitude", "x-vercel-ip-longitude"))
      }
      conn = { type: first(get, "ect"), downlink: num(first(get, "downlink")), rtt: num(first(get, "rtt")) }.compact
      v[:connection] = conn unless conn.empty?
      mobile = get.call("sec-ch-ua-mobile")
      hints = {
        model: first(get, "sec-ch-ua-model")&.delete('"'),
        platform: first(get, "sec-ch-ua-platform")&.delete('"'),
        platformVersion: first(get, "sec-ch-ua-platform-version")&.delete('"'),
        mobile: mobile == "?1" ? true : (mobile == "?0" ? false : nil)
      }.compact
      v[:hints] = hints unless hints.empty?
      v = v.compact
      ip || ua ? v : nil
    rescue StandardError
      nil
    end

    def clip(v, max = 512)
      return nil if v.nil?

      t = v.to_s.strip
      t.empty? ? nil : t[0, max]
    end

    def first(get, *names)
      names.each do |n|
        v = clip(get.call(n))
        return v if v
      end
      nil
    end

    def num(v)
      v.nil? ? nil : Float(v)
    rescue ArgumentError, TypeError
      nil
    end

    def unq(v)
      v.nil? ? nil : URI.decode_www_form_component(v)
    rescue StandardError
      v
    end
  end
end
