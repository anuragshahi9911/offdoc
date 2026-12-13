#!/usr/bin/env ruby
# Minimal App Store Connect API client: scripts/asc.rb GET /v1/apps?filter[bundleId]=...
# Reads the .p8 by path (never printed). Env: ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER.
require 'openssl'; require 'json'; require 'net/http'; require 'base64'
method, path, body = ARGV
# Settings: environment, or a file outside the repo (OFFDOC_ENV, default ~/.config/offdoc/release.env).
env_file = ENV.fetch('OFFDOC_ENV', File.expand_path('~/.config/offdoc/release.env'))
if File.exist?(env_file)
  File.foreach(env_file) do |line|
    next unless line =~ /\A\s*([A-Z_]+)="?(.*?)"?\s*\z/
    ENV[$1] ||= $2.gsub('$HOME', Dir.home)
  end
end
key_path = ENV.fetch('ASC_KEY_PATH') { abort "Set ASC_KEY_PATH (environment or #{env_file})" }
kid = ENV.fetch('ASC_KEY_ID') { abort 'Set ASC_KEY_ID' }; iss = ENV.fetch('ASC_ISSUER') { abort 'Set ASC_ISSUER' }
b64 = ->(s) { Base64.urlsafe_encode64(s, padding: false) }
head = b64.(JSON.generate(alg: 'ES256', kid: kid, typ: 'JWT'))
now = Time.now.to_i
claims = b64.(JSON.generate(iss: iss, iat: now, exp: now + 900, aud: 'appstoreconnect-v1'))
key = OpenSSL::PKey::EC.new(File.read(key_path))
der = key.sign(OpenSSL::Digest::SHA256.new, "#{head}.#{claims}")
asn = OpenSSL::ASN1.decode(der); sig = asn.value.map { |i| i.value.to_s(2).rjust(32, "\0") }.join
token = "#{head}.#{claims}.#{b64.(sig)}"
uri = URI("https://api.appstoreconnect.apple.com#{path}")
req = Net::HTTP.const_get(method.capitalize).new(uri)
req['Authorization'] = "Bearer #{token}"; req['Content-Type'] = 'application/json'
req.body = body if body
res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
puts res.body.to_s.empty? ? "HTTP #{res.code}" : res.body
exit(res.code.to_i < 400 ? 0 : 1)
