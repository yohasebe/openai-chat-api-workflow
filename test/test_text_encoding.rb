# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "socket"
require "tmpdir"

require_relative "workflow_dir"

# The scripts as they ship, run without a language setting and given text that
# is not in English.
class TestTextEncoding < Minitest::Test
  PLIST = JSON.parse(`plutil -convert json -o - "#{File.join(ALFRED_WORKFLOW_DIR, "info.plist")}"`)
  SCRIPTS = PLIST["objects"].map { |o| [o["uid"], o.dig("config", "script").to_s, o.dig("config", "type")] }
  RUBY = 2

  QUESTION = "日本語 あ「猫」 café"
  SYSTEM = "丁寧に答える"
  ANSWER = "はい、猫です"

  def setup
    @cache = File.realpath(Dir.mktmpdir)
    @bin = File.join(@cache, "bin")
    FileUtils.mkdir_p(@bin)
    # Keeps what is copied, together with the language setting it was copied under.
    File.write(File.join(@bin, "pbcopy"), "#!/bin/sh\nprintf '%s\\n' \"$LC_ALL\" > '#{@cache}/copied'\ncat >> '#{@cache}/copied'\n")
    File.chmod(0o755, File.join(@bin, "pbcopy"))
    @requests = []
    @server = TCPServer.new("127.0.0.1", 0)
    @api = Thread.new { loop { answer(@server.accept) } }
  end

  def teardown
    @api.kill
    @server.close
    FileUtils.rm_rf(@cache)
  end

  def answer(socket)
    path = socket.gets.split[1]
    length = 0
    while (line = socket.gets) && line != "\r\n"
      length = line.split[1].to_i if line =~ /\Acontent-length:/i
    end
    request = JSON.parse(socket.read(length).force_encoding("UTF-8"))
    @requests << request
    reply = { "status" => "completed", "output" => [{ "type" => "message", "role" => "assistant", "content" => [{ "type" => "output_text", "text" => ANSWER }] }] }
    type = "application/json"
    if path.include?("/images")
      reply = { "error" => { "message" => "no image" } }
      status = "400 Bad Request"
    elsif request["stream"]
      type = "text/event-stream"
      events = [{ "type" => "response.output_text.delta", "delta" => ANSWER }, { "type" => "response.completed", "response" => reply }]
    end
    body = (events ? events.map { |event| "data: #{event.to_json}\n\n" }.join : reply.to_json).b
    socket.write("HTTP/1.1 #{status || "200 OK"}\r\nContent-Type: #{type}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n".b + body)
  ensure
    socket.close
  end

  # Only what is listed here is set, so there is no LANG or LC_ALL.
  def run_script(uid, input = nil, **settings)
    script = SCRIPTS.find { |id, _| id.start_with?(uid) }[1]
    env = { "PATH" => "#{@bin}:/usr/bin:/bin", "HOME" => @cache, "alfred_workflow_cache" => @cache,
            "cache_file" => File.join(@cache, "webui.html"), "apikey" => "test", "api_base" => "http://127.0.0.1:#{@server.addr[1]}/v1",
            "model" => "gpt-6-luna", "reasoning_effort" => "none", "ig_model" => "gpt-image-2.5-flare", "max_characters" => "1000",
            "timeout" => "10", "memory_span" => "4", "streaming" => "0", "mode" => "text", "loopback" => "127.0.0.1",
            "system_content" => SYSTEM }.merge(settings.map { |key, value| [key.to_s, value] }.to_h)
    IO.popen([env, "/usr/bin/ruby", "-e", script, *input, { chdir: ALFRED_WORKFLOW_DIR, unsetenv_others: true, err: File::NULL }], &:read).force_encoding("UTF-8")
  end

  # Reads the streamed answer to its end, as the page does.
  def read_stream(port)
    socket = begin
      TCPSocket.new("127.0.0.1", port)
    rescue SystemCallError
      sleep 0.02
      retry
    end
    socket.write("GET / HTTP/1.1\r\nHost: 127.0.0.1:#{port}\r\nOrigin: http://127.0.0.1:8787\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGVzdA==\r\nSec-WebSocket-Version: 13\r\n\r\n")
    socket.read.force_encoding("UTF-8")
  ensure
    socket&.close
  end

  def sent
    assert_equal 1, @requests.size, "the question was not sent"
    @requests.first.to_json
  end

  def test_a_question_typed_in_alfred
    output = run_script("53776A78", QUESTION)
    assert_includes sent, QUESTION
    assert_includes sent, SYSTEM
    assert_includes output, ANSWER
    language, copied = File.read(File.join(@cache, "copied"), encoding: "UTF-8").split("\n", 2)
    assert_equal "en_US.UTF-8", language
    assert_includes copied, QUESTION
  end

  def test_a_question_from_a_recording
    run_script("0E4E3B8A", QUESTION)
    assert_includes sent, QUESTION
  end

  def test_a_question_from_the_web_ui
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    reader = Thread.new { read_stream(port) }
    run_script("3D0B8522", "text gpt-6-luna none none 4 10 0 #{QUESTION}||SYSTEM_PROMPT||#{SYSTEM}", websocket_port: port.to_s, http_port: "8787")
    assert_includes sent, QUESTION
    assert_includes sent, SYSTEM
    assert_includes reader.value, ANSWER
    assert_includes File.read(File.join(@cache, "data.json"), encoding: "UTF-8"), QUESTION
  end

  def test_an_image_prompt
    run_script("DAB12723", QUESTION, image_size_gpt: "auto", quality_gpt: "auto", moderation_gpt: "auto", background_gpt: "auto")
    assert_includes sent, QUESTION
  end

  def test_an_image_prompt_from_the_web_ui
    run_script("E8A9A4D6", "gpt_image gpt-image-2.5-flare auto auto auto auto 10 #{QUESTION}")
    assert_includes sent, QUESTION
  end

  def test_the_waiting_page_and_the_start_page
    page = File.join(@cache, "webui.html")
    assert_equal "true", run_script("1D427D1C", QUESTION)
    assert_includes File.read(page, encoding: "UTF-8"), QUESTION
    assert_equal "true", run_script("1150E10F", last_message: QUESTION)
    assert_includes File.read(page, encoding: "UTF-8"), QUESTION
    assert_includes File.read(page, encoding: "UTF-8"), SYSTEM
  end

  def test_a_recording_whose_path_is_not_in_english
    path = File.join(@cache, "uploads", "upload_1_録音.wav")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "x")
    assert_equal path, run_script("92EF3923", { message: "AUDIO", path: path }.to_json)
    assert_includes run_script("92EF3923", { message: "AUDIO", path: "#{path}.wav" }.to_json), "❗️ ERROR"
  end

  def test_every_script_reads_its_input_as_utf8_from_the_start
    SCRIPTS.each do |uid, script, type|
      next unless type == RUBY && script =~ /^\s*require/

      first = script.lines.map(&:strip).find { |line| !line.empty? && !line.start_with?("#") }
      assert_match(/\Arequire ["']\.\/utf8["']\z/, first, uid)
      assert script.ascii_only?, uid
    end
  end
end
