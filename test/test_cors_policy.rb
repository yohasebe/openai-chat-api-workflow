# frozen_string_literal: true

require 'json'
require 'minitest/autorun'

require_relative "workflow_dir"
require File.join(ALFRED_WORKFLOW_DIR, "web_server")

# Which pages may use the local server and the streaming port: only those the
# server itself serves, and neither another site nor another local server.

class TestCorsPolicy < Minitest::Test
  def allowed?(origin, port = 8787)
    WebServer.own_page?(origin, port)
  end

  # --- Allowed origins ---

  def test_allows_its_own_pages
    assert allowed?("http://localhost:8787")
    assert allowed?("http://127.0.0.1:8787")
    assert allowed?("http://127.0.0.1", 80)
  end

  # --- Denied origins ---

  def test_rejects_other_local_servers
    refute allowed?("http://localhost:8080")
    refute allowed?("http://127.0.0.1")
    refute allowed?("https://localhost:8787")
  end

  def test_rejects_empty_string
    refute allowed?("")
  end

  def test_rejects_nil
    refute allowed?(nil)
  end

  def test_rejects_external_domain
    refute allowed?("http://evil.com")
    refute allowed?("https://attacker.example.com")
  end

  def test_rejects_subdomain_trick
    # Must not be fooled by domains that end with "localhost"
    refute allowed?("http://localhost.evil.com:8787")
    refute allowed?("http://evil.localhost:8787")
  end

  def test_rejects_loopback_lookalikes
    # Only exact 127.0.0.1 is allowed; 127.0.0.2 and other private IPs are not
    refute allowed?("http://127.0.0.2:8787")
    refute allowed?("http://10.0.0.1:8787")
    refute allowed?("http://192.168.1.1:8787")
    refute allowed?("http://0.0.0.0:8787")
  end

  def test_rejects_ipv6_loopback
    # IPv6 loopback [::1] is not currently whitelisted — WEBrick binds to IPv4
    refute allowed?("http://[::1]")
    refute allowed?("http://[::1]:8787")
  end

  def test_rejects_embedded_loopback
    # Prevent userinfo / path injection tricks
    refute allowed?("http://localhost@evil.com")
    refute allowed?("http://localhost/path")
    refute allowed?("http://localhost:8787/../")
  end

  def test_rejects_javascript_scheme
    refute allowed?("javascript://localhost")
    refute allowed?("data:text/html,<script>")
    refute allowed?("file:///")
  end

  def test_rejects_unusual_schemes
    refute allowed?("ws://localhost")
    refute allowed?("ftp://localhost")
  end

  def test_rejects_uppercase_scheme
    refute allowed?("HTTP://localhost:8787")
  end

  def test_rejects_trailing_characters
    refute allowed?("http://localhost:8787\n")
    refute allowed?("http://localhost:8787 ")
    refute allowed?("http://localhost:8787\t")
  end

  def test_rejects_port_with_non_digit
    refute allowed?("http://localhost:abc")
    refute allowed?("http://localhost:80a")
  end

  def test_rejects_null_origin
    # Browsers send "null" Origin for sandboxed/file contexts
    refute allowed?("null")
  end
end

# The server's own helpers, taken from the info.plist that ships.
class TestForeignRequestRefusal < Minitest::Test
  Response = Struct.new(:headers, :status, :content_type, :body) do
    def [](key) headers[key] end
    def []=(key, value) headers[key] = value end
  end

  plist = JSON.parse(`plutil -convert json -o - "#{File.join(ALFRED_WORKFLOW_DIR, "info.plist")}"`)
  server = plist["objects"].map { |o| o.dig("config", "script").to_s }.find { |s| s.include?("refuse_foreign") }
  helpers = server[/^apply_cors = lambda do.*?^end\n\nrefuse_foreign = lambda do.*?^end\n/m]
  HELPERS = eval("http_port = 8787\n" + helpers + "\n[apply_cors, refuse_foreign]")

  def check(origin)
    req = origin ? { "Origin" => origin } : {}
    res = Response.new({})
    [HELPERS[0].call(req, res), res]
  end

  def test_loopback_page_is_allowed_and_may_read_the_response
    allowed, res = check("http://127.0.0.1:8787")
    assert allowed
    assert_equal "http://127.0.0.1:8787", res["Access-Control-Allow-Origin"]
  end

  def test_request_without_an_origin_is_allowed
    allowed, = check(nil)
    assert allowed
  end

  def test_other_site_is_refused
    allowed, res = check("https://evil.example")
    refute allowed
    assert_nil res["Access-Control-Allow-Origin"]
  end

  def test_refusal_is_a_403_with_a_reason
    res = Response.new({})
    HELPERS[1].call(res)
    assert_equal 403, res.status
    assert JSON.parse(res.body)["error"]
  end
end

# The local server answers only requests addressed to this Mac, so a site that
# points its own name at 127.0.0.1 gets nothing.
class TestForeignHostRefusal < Minitest::Test
  plist = JSON.parse(`plutil -convert json -o - "#{File.join(ALFRED_WORKFLOW_DIR, "info.plist")}"`)
  script = plist["objects"].map { |o| o.dig("config", "script").to_s }.find { |s| s.include?("refuse_foreign") }
  GUARD = script[/^server\.define_singleton_method\(:service\) do.*?^end\n/m]

  Response = Struct.new(:status, :content_type, :body)

  def status_for(host)
    server = Class.new { def service(_req, res) res.status = 200 end }.new
    eval(GUARD)
    res = Response.new
    server.service({ "Host" => host }, res)
    res.status
  end

  def test_only_loopback_names_are_served
    assert_equal [200, 200, 200], ["127.0.0.1:8787", "localhost:8787", "LOCALHOST"].map { |host| status_for(host) }
    assert_equal [403, 403, 403, 403], ["example.com:8787", "127.0.0.1.example.com", "", nil].map { |host| status_for(host) }
  end
end
