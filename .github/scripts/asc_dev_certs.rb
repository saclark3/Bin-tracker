# Lists or revokes "Apple Development" signing certificates through the App Store Connect API.
#
# Why: every TestFlight run starts on a fresh Mac, so Xcode's automatic signing makes a new
# development certificate each time. Apple caps how many an account can have, and once the cap
# is hit, archiving fails with "Your account has reached the maximum number of certificates".
# The workflow notes which certificates exist before archiving and revokes only the new ones
# afterwards. Uploads use Apple's cloud distribution signing, so revoking a development
# certificate doesn't affect builds already on TestFlight.
#
# Usage (needs KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID):
#   ruby asc_dev_certs.rb list            # one certificate ID per line
#   ruby asc_dev_certs.rb revoke ID...    # revoke these certificates
#   ruby asc_dev_certs.rb revoke-all      # revoke every development certificate on the account
require "openssl"
require "json"
require "base64"
require "net/http"
require "uri"

API = "https://api.appstoreconnect.apple.com/v1"
TYPES = "DEVELOPMENT,IOS_DEVELOPMENT"

def b64url(data) = Base64.urlsafe_encode64(data, padding: false)

def token
  key = OpenSSL::PKey::EC.new(File.read(ENV.fetch("KEY_PATH")))
  header = { alg: "ES256", kid: ENV.fetch("ASC_KEY_ID"), typ: "JWT" }
  now = Time.now.to_i
  claims = { iss: ENV.fetch("ASC_ISSUER_ID"), iat: now, exp: now + 600, aud: "appstoreconnect-v1" }
  input = "#{b64url(header.to_json)}.#{b64url(claims.to_json)}"
  # OpenSSL gives a DER signature; JWT wants raw 32-byte r || s.
  der = key.sign(OpenSSL::Digest.new("SHA256"), input)
  r, s = OpenSSL::ASN1.decode(der).value.map { |n| n.value.to_s(2).rjust(32, "\0") }
  "#{input}.#{b64url(r + s)}"
end

def request(method, path)
  uri = URI(path.start_with?("http") ? path : API + path)
  req = (method == :delete ? Net::HTTP::Delete : Net::HTTP::Get).new(uri)
  req["Authorization"] = "Bearer #{token}"
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(req) }
  unless res.is_a?(Net::HTTPSuccess)
    abort "App Store Connect #{method.upcase} #{uri.path} failed: #{res.code} #{res.body}"
  end
  res.body.to_s.empty? ? {} : JSON.parse(res.body)
end

def dev_certificates
  ids = []
  url = "/certificates?filter[certificateType]=#{TYPES}&fields[certificates]=name&limit=200"
  while url
    page = request(:get, url)
    ids.concat(page.fetch("data").map { |c| c["id"] })
    url = page.dig("links", "next")
  end
  ids
end

def revoke(ids)
  ids.each do |id|
    request(:delete, "/certificates/#{id}")
    puts "Revoked development certificate #{id}"
  end
  puts "No development certificates to revoke" if ids.empty?
end

case ARGV.shift
when "list" then puts dev_certificates
when "revoke" then revoke(ARGV)
when "revoke-all" then revoke(dev_certificates)
else abort "usage: asc_dev_certs.rb list | revoke ID... | revoke-all"
end
