# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "net/http"
require "socket"
require "tmpdir"

require_relative "workflow_dir"
require File.join(ALFRED_WORKFLOW_DIR, "web_server")
require File.join(ALFRED_WORKFLOW_DIR, "chat_attachments")
require File.join(ALFRED_WORKFLOW_DIR, "speech_synthesis")

# The web UI's server as it ships: the script in info.plist runs with a cache
# folder of its own, and the tests send it requests.
class TestWebServer < Minitest::Test
  plist = JSON.parse(`plutil -convert json -o - "#{File.join(ALFRED_WORKFLOW_DIR, "info.plist")}"`)
  SCRIPT = plist["objects"].map { |o| o.dig("config", "script").to_s }.find { |s| s.include?("mount_proc '/upload'") }
  CACHE = File.realpath(Dir.mktmpdir)
  PORT = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }

  def self.start
    env = { "alfred_workflow_cache" => CACHE, "cache_file" => File.join(CACHE, "webui.html"), "http_port" => PORT.to_s,
            "http_keep_alive" => "60", "max_characters" => "20" }
    pid = spawn(env, "/usr/bin/ruby", "-e", SCRIPT, chdir: ALFRED_WORKFLOW_DIR, out: File::NULL, err: File::NULL)
    Minitest.after_run do
      Process.kill("KILL", pid)
      Process.wait(pid)
      FileUtils.rm_rf(CACHE)
    end
    WebServer.wait_until_running("127.0.0.1", PORT)
  end
  RUNNING = start

  def setup
    assert RUNNING, "the server did not start"
  end

  def cached(name, content)
    path = File.join(CACHE, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
    path
  end

  def send_request(request, host: "127.0.0.1:#{PORT}", origin: nil)
    request["Host"] = host
    request["Origin"] = origin if origin
    Net::HTTP.start("127.0.0.1", PORT) { |http| http.request(request) }
  end

  def get(path, **options)
    send_request(Net::HTTP::Get.new(path), **options)
  end

  def upload(content, name, **options)
    request = Net::HTTP::Post.new("/upload")
    request.set_form([["file", content, { filename: name }]], "multipart/form-data")
    send_request(request, **options)
  end

  def own_page
    "http://127.0.0.1:#{PORT}"
  end

  def test_the_speech_settings_are_only_the_two_the_page_shows
    reply = get("/speech-settings", origin: "https://example.com")
    assert_equal "200", reply.code
    assert_nil reply["Access-Control-Allow-Origin"]
    assert_equal %w[speak voice], JSON.parse(reply.body).keys.sort
    assert_equal "403", get("/speech-settings", host: "example.com").code
  end

  def test_the_latest_version_is_told_to_the_page_only
    cached("latest_version.json", JSON.generate("asked" => Time.now.to_i, "version" => "9.8.7"))
    assert_equal({ "version" => "9.8.7" }, JSON.parse(get("/latest-version").body))
    assert_equal "403", get("/latest-version", origin: "https://example.com").code
  end

  def test_an_upload_is_kept_under_a_name_of_its_own
    bytes = (0..255).map(&:chr).join.b
    replies = Array.new(2) { JSON.parse(upload(bytes, "a|b.pdf", origin: own_page).body) }
    paths = replies.map { |reply| reply["path"] }
    assert_equal 2, paths.uniq.length
    paths.each do |path|
      assert_equal File.join(CACHE, "uploads"), File.dirname(path)
      assert_match(/\Aupload_\d+_\h{8}_a_b\.pdf\z/, File.basename(path))
      assert_equal bytes, File.binread(path)
    end
    assert_equal "a|b.pdf", replies.first["filename"]
  end

  def test_an_upload_that_is_too_large_is_refused_before_it_is_read
    [["Content-Length: #{60 * 1024 * 1024}", "413"], ["Transfer-Encoding: chunked", "411"]].each do |header, status|
      socket = TCPSocket.new("127.0.0.1", PORT)
      socket.write("POST /upload HTTP/1.1\r\nHost: 127.0.0.1:#{PORT}\r\nContent-Type: multipart/form-data; boundary=x\r\n#{header}\r\n\r\n")
      assert IO.select([socket], nil, nil, 5), "no answer without the body"
      assert_includes socket.gets, status
      socket.close
    end
  end

  def test_other_pages_cannot_make_it_act
    ["https://example.com", "http://127.0.0.1:#{PORT + 1}", "null"].each do |origin|
      assert_equal "403", send_request(Net::HTTP::Post.new("/tts"), origin: origin).code
      assert_equal "403", upload("x", "a.txt", origin: origin).code
    end
  end

  def test_a_foreign_name_for_this_mac_gets_nothing
    cached("data.json", '{"messages":[]}')
    assert_equal "200", get("/export").code
    assert_equal "403", get("/export", host: "example.com:#{PORT}").code
  end

  def test_a_program_that_keeps_the_connection_open_is_not_waited_for
    other = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new { Array.new(2) { other.accept.tap { |socket| socket.write("HTTP/1.1 200 OK\r\n") } } }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    refute WebServer.running?("127.0.0.1", other.addr[1])
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 6
    thread.value.each(&:close)
    other.close
  end

  def test_only_media_in_the_cache_is_served
    cached("made.png", "image")
    cached("uploads/upload_1_00000000_a.png", "uploaded")
    cached("data.json", "{}")
    Dir.mktmpdir do |elsewhere|
      File.write(File.join(elsewhere, "secret.png"), "secret")
      File.symlink(File.join(elsewhere, "secret.png"), File.join(CACHE, "link.png"))
      assert_equal "image", get("/images/made.png").body
      assert_equal "uploaded", get("/images/uploads/upload_1_00000000_a.png").body
      assert_equal "404", get("/images/link.png").code
      assert_equal "404", get("/images/data.json").code
      assert_equal "404", get("/images/%2e%2e%2f#{File.basename(elsewhere)}%2fsecret.png").code
    end
  end

  def test_an_upload_does_not_follow_a_link_out_of_the_cache
    Dir.mktmpdir do |elsewhere|
      uploads = File.join(CACHE, "uploads")
      FileUtils.rm_rf(uploads)
      File.symlink(elsewhere, uploads)
      assert_equal "500", upload("x", "a.txt", origin: own_page).code
      assert_empty Dir.children(elsewhere)
      File.write(File.join(elsewhere, "a.txt"), "secret")
      _, path = ChatAttachments.split_upload("hi ||UPLOAD_FILE|| #{uploads}/a.txt", CACHE)
      refute File.exist?(path)
      File.delete(uploads)
    end
  end

  def test_the_page_can_ask_whether_a_request_is_running
    assert_equal "no", get("/working").body
    File.open(File.join(CACHE, "pid"), "w") do |file|
      file.flock(File::LOCK_EX)
      file.write(Process.pid)
      file.flush
      assert_equal "yes", get("/working").body
    end
  end

  def test_text_beyond_the_limit_is_not_read_aloud
    request = Net::HTTP::Post.new("/tts")
    request.set_form_data("text" => "x" * 21)
    assert_equal "413", send_request(request, origin: own_page).code
  end

  def test_a_text_read_before_is_not_made_again
    voice, model, style = SpeechSynthesis.settings.values_at("tts_voice", "tts_model", "tts_instructions")
    path = SpeechSynthesis.cache_path(CACHE, text: "Read this.", voice: voice, model: model, style: style)
    File.binwrite(path, "sound")
    request = Net::HTTP::Post.new("/tts")
    request.set_form_data("text" => " Read this.\n")
    reply = JSON.parse(send_request(request, origin: own_page).body)
    assert_equal "/audio/#{File.basename(path)}", reply["url"]
    assert_equal "sound", get(reply["url"]).body
  ensure
    FileUtils.rm_f(path)
  end

  def test_another_program_on_the_port_is_not_taken_for_the_server
    other = TCPServer.new("127.0.0.1", 0)
    thread = Thread.new do
      ["HTTP/1.0 200 OK\r\n\r\nhello", "HTTP/1.0 404 Not Found\r\nServer: WEBrick\r\n\r\n"].each do |reply|
        socket = other.accept
        socket.gets
        socket.write(reply)
        socket.close
      end
    end
    assert WebServer.running?("127.0.0.1", PORT)
    refute WebServer.running?("127.0.0.1", other.addr[1])
    thread.join
    other.close
  end
end
