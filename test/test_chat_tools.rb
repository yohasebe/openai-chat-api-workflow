# frozen_string_literal: true

require 'minitest/autorun'
require 'json'
require 'tmpdir'
require 'fileutils'
require 'webrick'
require 'socket'

require_relative "workflow_dir"
require_relative "replace_method"

TOOLS_TEST_CACHE = Dir.mktmpdir
ENV["alfred_workflow_cache"] = TOOLS_TEST_CACHE
require File.join(ALFRED_WORKFLOW_DIR, "openai_chat_streaming")

# No notifications on screen during the tests.
def _notify(*); end
require File.join(ALFRED_WORKFLOW_DIR, "generate_history_html")
require File.join(ALFRED_WORKFLOW_DIR, "cache_cleanup")
require File.join(ALFRED_WORKFLOW_DIR, "chat_import")

Minitest.after_run { FileUtils.remove_entry(TOOLS_TEST_CACHE) }

class IO
  class << self
    alias_method :_tools_popen, :popen
    def popen(cmd, *args, &blk)
      cmd.to_s.include?("pbcopy") ? nil : _tools_popen(cmd, *args, &blk)
    end
  end
end

# WEBrick's procs answer only GET and POST as they come.
class WEBrick::HTTPServlet::ProcHandler
  alias do_DELETE do_GET
end

# Stands in for the API: takes uploads and deletions, and answers /responses
# with the events or the object a test gives it.
class FakeApi
  attr_reader :requests, :live_files, :deleted
  attr_accessor :reply, :refuse_uploads, :upload_delay, :line_format, :on_question

  def initialize
    @requests = []
    @live_files = {}
    @deleted = []
    @lock = Mutex.new
    @server = WEBrick::HTTPServer.new(Port: 0, BindAddress: "127.0.0.1", Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
    @server.mount_proc("/v1/files") { |req, res| files(req, res) }
    @server.mount_proc("/v1/responses") { |req, res| responses(req, res) }
    @thread = Thread.new { @server.start }
    sleep 0.005 until @server.status == :Running
  end

  def base
    "http://127.0.0.1:#{@server.config[:Port]}/v1"
  end

  def stop
    @server.shutdown
    @thread.join
  end

  private

  def files(req, res)
    res["Content-Type"] = "application/json"
    if req.request_method == "DELETE"
      id = File.basename(req.path)
      @lock.synchronize { @live_files.delete(id); @deleted << id }
      res.body = { "id" => id, "deleted" => true }.to_json
    elsif refuse_uploads
      res.status = 400
      res.body = { "error" => { "message" => "refused" } }.to_json
    else
      id = @lock.synchronize { "file-#{@live_files.size + @deleted.size + 1}".tap { |new_id| @live_files[new_id] = req.body } }
      sleep upload_delay if upload_delay
      res.body = { "id" => id }.to_json
    end
  end

  def responses(req, res)
    @requests << JSON.parse(req.body)
    on_question&.call
    if reply.is_a?(Array)
      res["Content-Type"] = "text/event-stream"
      stream = reply.map { |event| event.is_a?(String) ? "data: #{event}\n\n" : "event: #{event["type"]}\ndata: #{event.to_json}\n\n" }.join
      res.body = line_format ? stream.gsub("data: ", "data:").gsub("\n", "\r\n") : stream
    else
      res["Content-Type"] = "application/json"
      res.body = reply.to_json
    end
  end
end

class TestChatTools < Minitest::Test
  DATA_PATH = File.join(TOOLS_TEST_CACHE, "data.json")
  PNG = "\x89PNG\r\n\x1A\nnot a real picture".b
  IMAGE_OPTIONS = { "model" => "gpt-image-2.6-flare", "size" => "auto", "quality" => "low", "moderation" => "", "background" => nil }.freeze

  def setup
    Dir.glob(File.join(TOOLS_TEST_CACHE, "*")).each { |path| FileUtils.remove_entry(path) }
    @source_dir = Dir.mktmpdir
    @api = FakeApi.new
    @api.reply = answer("OK")
  end

  def teardown
    @api.stop
    FileUtils.remove_entry(@source_dir)
  end

  # --- the request ---

  def test_tools_are_off_unless_asked_for
    ask
    refute request.key?("tools")
    assert_equal [false, false], saved.values_at("web_search", "create_images")
  end

  def test_tools_follow_the_switches
    ask(web_search: "1", create_images: "true", image_options: IMAGE_OPTIONS)
    assert_equal [
      { "type" => "web_search" },
      { "type" => "image_generation", "model" => "gpt-image-2.6-flare", "size" => "auto", "quality" => "low" }
    ], request["tools"]
    assert_equal [true, true], saved.values_at("web_search", "create_images")
    assert_equal false, request["store"]
  end

  def test_a_retired_image_model_becomes_the_default
    ask(create_images: true, image_options: { "model" => "gpt-image-1" })
    assert_equal ModelConfig::DEFAULT_IMAGE_MODEL, request["tools"].first["model"]
  end

  def test_images_need_a_conversation_to_appear_in
    ask(create_images: true, data_path: nil)
    refute request.key?("tools")
  end

  # --- what the model is told about the page ---

  def test_a_request_for_a_picture_is_met_with_the_switch_when_it_is_off
    stream
    assert_includes request["instructions"], "turn on \"Create images\" and send"
    refute_includes request["instructions"], "Edit image"
    stream(create_images: true)
    refute_includes request["instructions"], "turn on"
  end

  def test_edit_image_is_named_when_the_chat_has_an_image
    stream(upload_image: source("photo.png", PNG))
    assert_includes request["instructions"], "Edit image"
  end

  def test_large_type_has_no_switch_to_name
    ask
    refute_includes request["instructions"], "Create images"
  end

  def test_the_chat_keeps_the_system_prompt_as_written
    @api.reply = [{ "type" => "response.completed", "response" => answer("OK") }]
    stream(system_content: "Be brief.", emoji: true)
    assert_match(/\ABe brief\.\n\nAdd emojis.*turn on "Create images"/m, request["instructions"])
    assert_equal({ "role" => "system", "content" => "Be brief." }, saved["messages"].first)
  end

  # --- files in later turns ---

  def test_a_file_is_sent_again_with_the_next_question
    ask(upload_image: source("notes.txt", "the word is OTTER"))
    attachment = saved["messages"][1]["attachment"]
    assert_equal "notes.txt", attachment["name"]
    assert_equal "the word is OTTER", File.read(File.join(TOOLS_TEST_CACHE, attachment["id"]))

    ask(mode: "chat", text: "and now?")
    first = request["input"].first
    assert_equal %w[input_text input_file input_text], first["content"].map { |part| part["type"] }
    assert_equal ["[File: notes.txt]", "hello"], first["content"].map { |part| part["text"] }.compact
    without_ids = @api.requests.map { |body| body["input"].first["content"].map { |part| part.reject { |key, _| key == "file_id" } } }
    assert_equal without_ids[0], without_ids[1], "the same input again can be cached"
    assert_equal %w[role content], first.keys
    refute_equal file_ids(@api.requests[0]), file_ids(request), "each turn uploads its own copy"
    assert_empty @api.live_files, "nothing is left at the API"
    assert_equal 2, @api.deleted.size
  end

  def test_an_attached_image_is_sent_again
    ask(upload_image: source("photo.png", PNG))
    ask(mode: "chat")
    assert_equal "input_image", request["input"].first["content"].first["type"]
  end

  def test_a_file_outside_the_memory_span_is_not_sent
    ask(upload_image: source("notes.txt", "x"))
    ask(mode: "chat", memory_span: 1)
    assert_empty file_ids(request)
  end

  def test_a_file_gone_from_the_cache_is_said_to_be_missing
    ask(upload_image: source("notes.txt", "x"))
    File.delete(File.join(TOOLS_TEST_CACHE, saved["messages"][1]["attachment"]["id"]))
    ask(mode: "chat")
    assert_empty file_ids(request)
    assert_includes request["input"].first["content"].first["text"], "notes.txt belongs here but is not available"
  end

  def test_an_imported_chat_cannot_name_other_files
    secret = File.join(@source_dir, "secret.txt")
    File.write(secret, "x")
    File.write(File.join(TOOLS_TEST_CACHE, "workflow.log"), "x")
    link = "#{SecureRandom.uuid}.txt"
    File.symlink(secret, File.join(TOOLS_TEST_CACHE, link))
    ["workflow.log", "data.json", "../#{File.basename(@source_dir)}/secret.txt", secret, link, 5, nil].each do |id|
      File.write(DATA_PATH, { "messages" => [
        { "role" => "user", "content" => "hi", "attachment" => { "id" => id, "name" => "a.txt" } },
        { "role" => "assistant", "content" => "hello", "images" => [id] }
      ] }.to_json)
      ask(mode: "chat")
      assert_empty file_ids(request), id.inspect
    end
  end

  def test_a_file_id_from_an_older_chat_is_not_sent
    File.write(DATA_PATH, { "messages" => [
      { "role" => "user", "content" => [{ "type" => "file", "file_id" => "file-old", "filename" => "a.pdf" }, { "type" => "text", "text" => "hi" }] },
      { "role" => "assistant", "content" => "hello" }
    ] }.to_json)
    ask(mode: "chat")
    assert_empty file_ids(request)
    assert_equal "[a.pdf was attached]", request["input"].first["content"].first["text"]
  end

  def test_the_newest_files_win_when_the_request_is_full
    ids = Array.new(3) { "#{SecureRandom.uuid}.txt" }
    ids.each { |id| File.write(File.join(TOOLS_TEST_CACHE, id), "x" * 10) }
    messages = ids.map { |id| { "role" => "user", "attachment" => { "id" => id, "name" => id } } }
    used = ChatAttachments::MAX_TOTAL_BYTES - 20
    assert_equal [ids[2], ids[1]], ChatAttachments.sendable_ids(messages, TOOLS_TEST_CACHE, used: used)
  end

  def test_a_failed_upload_stops_the_turn_and_leaves_nothing_behind
    ask(upload_image: source("notes.txt", "x"))
    before = File.read(DATA_PATH)
    @api.refuse_uploads = true
    out = ask_and_fail(mode: "chat")
    assert_includes out, "File upload failed"
    assert_equal 1, @api.requests.size
    assert_equal before, File.read(DATA_PATH)
    assert_empty @api.live_files
  end

  # --- images in the chat ---

  def test_an_image_is_kept_shown_and_sent_back
    @api.reply = answer("", images: [PNG])
    ask(create_images: true)
    id = saved["messages"].last["images"].first
    assert_equal PNG, File.binread(File.join(TOOLS_TEST_CACHE, id))
    [build_chat_html(DATA_PATH), build_history_html(DATA_PATH)].each do |page|
      assert_includes page[:html], "<img src=\"/images/#{id}\" alt=\"Generated image\">"
    end

    @api.reply = answer("done")
    ask(mode: "chat", text: "make it blue")
    assistant, user = request["input"].last(2)
    assert_equal({ "role" => "assistant", "content" => "[Image created]" }, assistant)
    assert_equal %w[input_image input_text], user["content"].map { |part| part["type"] }
  end

  def test_an_image_missing_from_the_cache_gets_a_note
    File.write(DATA_PATH, { "messages" => [{ "role" => "assistant", "content" => "x", "images" => ["#{SecureRandom.uuid}.png", "' onerror='x.png", nil] }] }.to_json)
    html = build_chat_html(DATA_PATH)[:html]
    assert_equal 3, html.scan("not available on this Mac").size
    refute_includes html, "onerror"
  end

  def test_cleanup_keeps_the_files_of_the_conversation
    @api.reply = answer("", images: [PNG])
    ask(create_images: true, upload_image: source("notes.txt", "x"))
    File.write(File.join(TOOLS_TEST_CACHE, "#{SecureRandom.uuid}.txt"), "from an earlier chat")
    kept = [saved["messages"][1]["attachment"]["id"], saved["messages"].last["images"].first]
    auto_cleanup(max_age_days: 0)
    assert_equal (kept + ["data.json"]).sort, Dir.children(TOOLS_TEST_CACHE).reject { |name| name.start_with?("workflow.log") || name.end_with?(".lock") }.sort
  end

  # --- streaming ---

  def test_streaming_shows_progress_and_saves_the_final_answer
    text = "It is **so** ([site](https://example.com/))."
    @api.reply = [
      { "type" => "response.output_item.added", "item" => { "type" => "message", "phase" => "commentary" } },
      { "type" => "response.output_text.delta", "delta" => "I will look." },
      { "type" => "response.output_item.added", "item" => { "type" => "web_search_call" } },
      { "type" => "response.output_item.added", "item" => { "type" => "image_generation_call" } },
      { "type" => "response.output_item.added", "item" => { "type" => "message", "phase" => "final_answer" } },
      { "type" => "response.output_text.delta", "delta" => text },
      { "type" => "response.completed", "response" => answer(text, images: [PNG * 50_000], commentary: "I will look.") }
    ]
    frames, = stream(web_search: true, create_images: true)
    assert_equal ["PHASE:commentary", "TEXT:I will look.", "STATUS:Searching the web…", "STATUS:Creating an image…",
                  "PHASE:final_answer", "TEXT:#{text}", "END_OF_STREAM"], frames
    assert_equal text, saved["messages"].last["content"]
    assert_equal 1, saved["messages"].last["images"].size
  end

  def test_a_stream_without_a_closing_response_keeps_the_text
    @api.reply = [{ "type" => "response.output_text.delta", "delta" => "日本語" }, "[DONE]"]
    frames, = stream
    assert_equal ["TEXT:日本語", "END_OF_STREAM"], frames
    assert_equal "日本語", saved["messages"].last["content"]
  end

  def test_an_unfinished_stream_is_an_error_and_is_not_saved
    partial = { "type" => "response.output_text.delta", "delta" => "half" }
    {
      [partial] => "Incomplete response",
      [partial, { "type" => "response.incomplete", "response" => { "status" => "incomplete", "incomplete_details" => { "reason" => "content_filter" } } }] => "content_filter",
      [partial, { "type" => "response.failed", "response" => { "status" => "failed", "error" => { "code" => "server_error", "message" => "broke" } } }] => "broke",
      [partial, { "type" => "error", "code" => "rate_limit", "message" => "slow down" }] => "slow down"
    }.each do |events, expected|
      @api.reply = events
      frames, out = stream
      assert_includes out, expected
      assert_match(/\AERROR_JSON:.*#{expected}/, frames[-2])
      assert_equal "END_OF_STREAM", frames[-1]
      refute File.exist?(DATA_PATH), "a failed turn must not be saved"
    end
  end

  def test_other_line_endings_are_read
    @api.line_format = :crlf
    @api.reply = [{ "type" => "response.output_text.delta", "delta" => "日本語 🎉" }, { "type" => "response.completed", "response" => answer("日本語 🎉") }]
    frames, = stream
    assert_equal ["TEXT:日本語 🎉", "END_OF_STREAM"], frames
  end

  def test_a_failure_without_details_is_still_a_failure
    @api.reply = [{ "type" => "response.output_text.delta", "delta" => "half" }, { "type" => "response.failed" }]
    frames, = stream
    assert_match(/\AERROR_JSON:/, frames[-2])
    refute File.exist?(DATA_PATH)
  end

  def test_the_page_is_told_when_interim_text_ends
    @api.reply = [
      { "type" => "response.output_item.added", "item" => { "type" => "message", "phase" => "commentary" } },
      { "type" => "response.output_item.added", "item" => { "type" => "message" } },
      { "type" => "response.completed", "response" => answer("x") }
    ]
    frames, = stream
    assert_equal ["PHASE:commentary", "PHASE:final_answer", "END_OF_STREAM"], frames
  end

  def test_the_page_is_connected_while_the_key_is_read
    order = []
    original = ApiKey.method(:resolve)
    ApiKey.define_singleton_method(:resolve) do |key|
      20.times { order.include?(:page) ? break : sleep(0.05) }
      order << :key
      key
    end
    @on_connect = -> { order << :page }
    frames, = stream
    assert_equal "END_OF_STREAM", frames.last
    assert_equal [:page, :key], order
  ensure
    ApiKey.define_singleton_method(:resolve, original)
  end

  def test_a_key_that_cannot_be_read_is_reported_on_the_page
    original = ApiKey.method(:resolve)
    ApiKey.define_singleton_method(:resolve) { |_key| sleep 0.3; raise ApiKey::Error, "no such item" }
    frames, out = stream
    assert_equal "no such item", JSON.parse(frames[-2].delete_prefix("ERROR_JSON:"))["message"]
    assert_includes out, "no such item"
    assert_empty @api.requests
  ensure
    ApiKey.define_singleton_method(:resolve, original)
  end

  def test_another_site_cannot_read_the_answer
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    @api.reply = [{ "type" => "response.output_text.delta", "delta" => "secret" }, { "type" => "response.completed", "response" => answer("secret") }]
    received = nil
    reader = Thread.new do
      received = connect(port, "https://example.com").tap { |socket| socket.write("") }.read
      read_frames(port)
    end
    capture_io { ask(streaming: true, websocket_port: port) }
    assert_includes reader.value, "TEXT:secret"
    assert_equal "", received
  end

  # --- the conversation on disk ---

  def test_an_answer_does_not_overwrite_a_chat_opened_meanwhile
    ask
    newer = { "messages" => [{ "role" => "user", "content" => "another chat" }] }.to_json
    @api.on_question = -> { File.write(DATA_PATH, newer) }
    ask(mode: "chat")
    assert_equal newer, File.read(DATA_PATH)
  end

  def test_an_answer_does_not_join_a_new_empty_chat
    File.write(DATA_PATH, "")
    @api.on_question = -> { File.delete(DATA_PATH); File.write(DATA_PATH, "") }
    ask
    assert_equal "", File.read(DATA_PATH)
  end

  def test_the_chat_a_question_was_asked_in_is_the_one_continued
    ask(text: "first")
    history = read_history(DATA_PATH)
    other = { "messages" => [{ "role" => "user", "content" => "other chat" }] }.to_json
    File.write(DATA_PATH, other)
    ask(mode: "chat", text: "second", history: history)
    refute_includes request.to_json, "other chat"
    assert_includes request.to_json, "first"
    assert_equal other, File.read(DATA_PATH)
  end

  def test_a_saved_prompt_does_not_replace_the_question
    File.write(DATA_PATH, { "prompt" => "saved", "messages" => [] }.to_json)
    ask(mode: "chat", text: "mine")
    assert_equal "mine", request["input"].last["content"].last["text"]
  end

  def test_cancel_during_an_upload_leaves_nothing_at_the_api
    @api.upload_delay = 0.5
    path = source("notes.txt", "x")
    main = Thread.current
    Thread.new { wait_for_upload; main.raise(SignalException, "TERM") }
    assert_raises(SignalException) { ask(upload_image: path) }
    assert_equal 1, @api.deleted.size
    assert_empty @api.live_files
    assert_empty @api.requests
  end

  # --- what the web UI names ---

  def test_an_upload_path_stays_in_the_cache
    uploads = File.join(TOOLS_TEST_CACHE, "uploads")
    {
      "hi ||UPLOAD_FILE|| #{uploads}/a.pdf" => ["hi ", "#{uploads}/a.pdf"],
      "hi ||UPLOAD_FILE|| " => ["hi ", nil],
      "hi ||UPLOAD_FILE|| /etc/hosts ||UPLOAD_FILE|| " => ["hi ||UPLOAD_FILE|| /etc/hosts ", nil],
      "hi ||UPLOAD_FILE|| /etc/hosts" => ["hi ", "#{uploads}/hosts"],
      "hi ||UPLOAD_FILE|| #{TOOLS_TEST_CACHE}/x.png" => ["hi ", "#{TOOLS_TEST_CACHE}/x.png"],
      "hi ||UPLOAD_FILE|| #{TOOLS_TEST_CACHE}/data.json" => ["hi ", "#{uploads}/data.json"],
      "hi" => ["hi", nil]
    }.each { |argument, expected| assert_equal expected, ChatAttachments.split_upload(argument, TOOLS_TEST_CACHE), argument }
  end

  def test_upload_names_are_safe_and_readable
    name = ChatAttachments.upload_name("議事録 a||b/../c#{"長" * 80}.pdf")
    refute_match(%r{[|/]}, name)
    assert_operator name.bytesize, :<, 200
    assert_equal ".pdf", File.extname(name)
    assert_equal "議事録.pdf", ChatAttachments.original_name("/x/upload_1700000000_0a1b2c3d_議事録.pdf")
    assert_equal "upload_notes.txt", ChatAttachments.original_name("/x/upload_notes.txt")
  end

  def test_edit_message_gives_the_file_back
    ask(upload_image: source("notes.txt", "the word is OTTER"))
    restored = ChatAttachments.restore(saved["messages"][1], TOOLS_TEST_CACHE)
    assert_equal "notes.txt", restored["name"]
    assert_equal "the word is OTTER", File.read(restored["path"])
    assert_equal "notes.txt", ChatAttachments.original_name(restored["path"])
    assert_nil ChatAttachments.restore({ "role" => "user", "content" => "x" }, TOOLS_TEST_CACHE)
  end

  def test_the_file_name_is_shown_apart_from_the_question
    ask(upload_image: source("a<b.txt", "x"))
    assert_equal "hello", saved["messages"][1]["content"].first["text"]
    assert_includes build_chat_html(DATA_PATH)[:html], "a&lt;b.txt"
  end

  def test_typed_text_survives_the_address_it_travels_in
    # redir() in openai-js.html, after Alfred has decoded the address once.
    ["100% of C++ & #1", "%20 %2B %zz %7C", "a%25b", "日本語 100%", "a ||SYSTEM_PROMPT|| b"].each do |text|
      sent = text.gsub("%", "%25").gsub("+", "%2B").gsub("&", "%26").gsub("#", "%23").gsub("|", "%7C")
      refute_includes sent, "||"
      assert_equal text, ChatAttachments.typed_text(sent)
    end
  end

  def test_a_file_that_cannot_be_copied_is_reported
    path = source("notes.txt", "x")
    failing = ->(*) { raise Errno::ENOSPC }
    out, = capture_io do
      replace_method(IO, :copy_stream, failing) { assert_raises(SystemExit) { ask(upload_image: path) } }
    end
    assert_includes out, "could not be copied"
    assert_empty Dir.glob(File.join(TOOLS_TEST_CACHE, "*-*-*.txt"))
  end

  def test_text_from_alfred_is_sent_as_it_is
    ["100% of C++ & #1", 'say "#{1 + 1}" \\" `x` $HOME', "a%20b"].each do |text|
      ask(text: text)
      assert_equal text, request["input"].last["content"].last["text"]
    end
  end

  # --- import ---

  def test_import_takes_only_what_it_knows
    id = "#{SecureRandom.uuid}.pdf"
    picture = "#{SecureRandom.uuid}.png"
    import = source("chat.json", {
      "model" => "gpt-6-luna", "web_search" => true, "prompt" => "injected", "edit_attachment" => { "path" => "/etc/hosts" },
      "messages" => [
        { "role" => "user", "content" => "hi", "image_id" => "../x.png", "attachment" => { "id" => id, "name" => "a.pdf", "path" => "/x" }, "extra" => 1, "images" => [picture] },
        { "role" => "assistant", "content" => "hello", "images" => ["../../x", id, picture], "image_id" => picture }
      ]
    }.to_json)
    assert ChatImport.import(import, DATA_PATH)
    assert_equal({
      "model" => "gpt-6-luna", "web_search" => true, "messages" => [
        { "role" => "user", "content" => "hi", "attachment" => { "id" => id, "name" => "a.pdf" } },
        { "role" => "assistant", "content" => "hello", "images" => [picture] }
      ]
    }, saved)
  end

  def test_an_imported_file_is_always_shown
    file, picture = "#{SecureRandom.uuid}.pdf", "#{SecureRandom.uuid}.png"
    [file, picture].each { |id| File.write(File.join(TOOLS_TEST_CACHE, id), "x") }
    assert ChatImport.import(source("chat.json", { "messages" => [
      { "role" => "user", "content" => "hi", "image_id" => picture, "attachment" => { "id" => file, "name" => " " } }
    ] }.to_json), DATA_PATH)
    html = build_chat_html(DATA_PATH)[:html]
    assert_includes html, "file.pdf"
    assert_equal [file], ChatAttachments.sendable_ids(saved["messages"], TOOLS_TEST_CACHE)
    { "a.txt" => "a.txt.pdf", "\u200b" => "file.pdf", "a.PDF" => "a.PDF" }.each do |name, shown|
      assert_equal shown, ChatImport.label("id" => file, "name" => name)
    end
  end

  def test_cancel_as_uploads_start_leaves_nothing_at_the_api
    path = source("notes.txt", "x")
    main = Thread.current
    @api.upload_delay = 0.2
    uploaded = method(:wait_for_upload)
    original = Thread.method(:new)
    Thread.define_singleton_method(:new) do |*args, &block|
      thread = original.call(*args, &block)
      if main && Thread.current == main && caller.any? { |line| line.include?("in_parallel") }
        uploaded.call
        stopped, main = main, nil
        stopped.raise(SignalException, "TERM")
      end
      thread
    end
    assert_raises(SignalException) { ask(upload_image: path) }
    assert_equal 1, @api.deleted.size
    assert_empty @api.live_files
  ensure
    Thread.define_singleton_method(:new, original)
  end

  def test_a_refused_import_changes_nothing
    ask
    before = Dir.children(TOOLS_TEST_CACHE).sort.map { |name| [name, File.read(File.join(TOOLS_TEST_CACHE, name))] }
    image = { "type" => "image", "image_url" => { "url" => "data:image/png;base64,eA==" } }
    [
      { "messages" => [{ "role" => "user", "content" => [] }] }.to_json,
      { "messages" => [{ "role" => "user", "content" => " " }] }.to_json,
      { "messages" => [{ "role" => "assistant", "content" => "" }] }.to_json,
      { "messages" => [{ "role" => "user", "content" => [{ "type" => "text", "text" => " " }] }] }.to_json,
      { "messages" => [{ "role" => "user", "content" => [{ "type" => "text" }] }] }.to_json,
      { "messages" => [] }.to_json,
      { "messages" => [{ "role" => "system", "content" => "x" }] }.to_json,
      { "messages" => [{ "role" => "system", "content" => [{ "type" => "text", "text" => "x" }] }, { "role" => "user", "content" => "x" }] }.to_json,
      "not json", "[]", "{}", { "messages" => [{ "role" => "user", "content" => [image], "image_id" => "data.json" }] }.to_json].each do |content|
      refute ChatImport.import(source("bad.json", content), DATA_PATH)
    end
    assert_equal before, Dir.children(TOOLS_TEST_CACHE).sort.map { |name| [name, File.read(File.join(TOOLS_TEST_CACHE, name))] }
  end

  def test_embedded_files_of_an_imported_chat_are_sent
    File.write(DATA_PATH, { "messages" => [{ "role" => "user", "content" => [
      { "type" => "file", "file" => { "filename" => "a.pdf", "file_data" => "data:application/pdf;base64,eA==" } },
      { "type" => "image_url", "image_url" => { "url" => "data:image/png;base64,eA==" } },
      { "type" => "input_file", "file_id" => "file-old" }
    ] }] }.to_json)
    ask(mode: "chat")
    assert_equal [
      { "type" => "input_file", "filename" => "a.pdf", "file_data" => "data:application/pdf;base64,eA==" },
      { "type" => "input_image", "image_url" => "data:image/png;base64,eA==" },
      { "type" => "input_text", "text" => "[file was attached]" }
    ], request["input"].first["content"]
  end

  private

  def source(name, content)
    File.join(@source_dir, name).tap { |path| File.binwrite(path, content) }
  end

  def wait_for_upload
    2000.times { @api.live_files.empty? ? sleep(0.005) : return }
    raise "nothing was uploaded"
  end

  def request
    @api.requests.last
  end

  def saved
    JSON.parse(File.read(DATA_PATH, encoding: "UTF-8"))
  end

  def file_ids(body)
    body["input"].flat_map { |message| message["content"].is_a?(Array) ? message["content"] : [] }.map { |part| part["file_id"] }.compact
  end

  def answer(text, images: [], commentary: nil)
    output = images.map { |image| { "type" => "image_generation_call", "output_format" => "png", "result" => [image].pack("m0") } }
    output.unshift("type" => "message", "phase" => "commentary", "content" => [{ "type" => "output_text", "text" => commentary }]) if commentary
    output << { "type" => "message", "phase" => "final_answer", "content" => [{ "type" => "output_text", "text" => text }] }
    { "status" => "completed", "output" => output }
  end

  def ask(**options)
    text_query(**{ mode: "text", text: "hello", apikey: "test-key", model: ModelConfig::DEFAULT_CHAT_MODEL, speak: false,
                   max_characters: 10_000, timeout_sec: 30, api_base: @api.base, debug: false, memory_span: 20,
                   silent: true, data_path: DATA_PATH, cache_dir: TOOLS_TEST_CACHE }.merge(options))
  end

  def ask_and_fail(**options)
    out, = capture_io { assert_raises(SystemExit) { ask(**options) } }
    out
  end

  # Ask with streaming on, reading the WebSocket as the page does.
  def stream(**options)
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    reader = Thread.new { read_frames(port) }
    out, = capture_io do
      begin
        ask(**{ streaming: true, websocket_port: port }.merge(options))
      rescue SystemExit
        nil
      end
    end
    [reader.value, out]
  end

  def read_frames(port)
    socket = connect(port, "http://127.0.0.1:8787")
    nil until socket.gets == "\r\n"
    @on_connect&.call
    frames = []
    while (head = socket.read(2)) && head.bytesize == 2
      length = head.bytes[1]
      length = socket.read(2).unpack1("n") if length == 126
      length = socket.read(8).unpack1("Q>") if length == 127
      frames << socket.read(length).force_encoding("UTF-8")
    end
    frames
  ensure
    socket&.close
  end

  # Opens a WebSocket the way a page of the site +origin+ would.
  def connect(port, origin)
    socket = begin
      TCPSocket.new("127.0.0.1", port)
    rescue Errno::ECONNREFUSED
      sleep 0.02
      retry
    end
    socket.write("GET / HTTP/1.1\r\nHost: 127.0.0.1:#{port}\r\nOrigin: #{origin}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" \
                 "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n")
    socket
  end
end
