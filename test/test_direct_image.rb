# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "tmpdir"
require "zlib"
require "fileutils"

require_relative "workflow_dir"
require_relative "replace_method"

ENV["alfred_workflow_cache"] = Dir.mktmpdir
Minitest.after_run { FileUtils.remove_entry(ENV["alfred_workflow_cache"]) }
require File.join(ALFRED_WORKFLOW_DIR, "openai_image_generation")
require File.join(ALFRED_WORKFLOW_DIR, "generate_chat_html")
require File.join(ALFRED_WORKFLOW_DIR, "chat_import")

# No notifications on screen during the tests.
NOTES = []
def _notify(_title, message)
  NOTES << message
end

# An image made straight from a prompt becomes a turn of the chat.
class TestDirectImage < Minitest::Test
  ICON = File.join(ALFRED_WORKFLOW_DIR, "icon.png")
  OLD = "00000000-0000-4000-8000-000000000001.png"

  def setup
    @cache = workflow_cache_dir
    FileUtils.rm_rf(Dir.children(@cache).map { |name| File.join(@cache, name) })
    @path = File.join(@cache, "data.json")
    @saved_env = ENV.to_h.slice("system_content", "model", "save_path")
    ENV["system_content"] = "Be brief."
    ENV["model"] = "gpt-6-luna"
    ENV.delete("save_path")
    NOTES.clear
  end

  def teardown
    %w[system_content model save_path].each { |name| ENV[name] = @saved_env[name] }
  end

  # A complete image, as the API sends it.
  def image(text = "image")
    parts = [["IHDR", [1, 1, 8, 0, 0, 0, 0].pack("NNC5")], ["tEXt", "Title\0#{text}"], ["IDAT", Zlib::Deflate.deflate("\0\0")], ["IEND", ""]]
    ["\x89PNG\r\n\x1A\n".b + parts.map { |type, data| [data.bytesize].pack("N") + type + data.b + [Zlib.crc32(type + data)].pack("N") }.join].pack("m0")
  end

  def write_chat(messages, **more)
    File.write(@path, JSON.generate({ "messages" => messages, "model" => "gpt-6-luna" }.merge(more.transform_keys(&:to_s))))
  end

  def chat
    JSON.parse(File.read(@path))
  end

  # Runs the request with an API that returns `results`. `meanwhile` runs
  # while the image is being made.
  def make(text: "An apple", continues: false, source: nil, streaming: "1", results: [image], meanwhile: -> {}, **chat)
    request = source ? :send_multipart_query : :send_query
    original = method(request)
    self.class.send(:define_method, request) do |params: nil, **_|
      @sent = params && params[:image].first.split(",").last.unpack1("m")
      meanwhile.call
      results.map { |data| { "b64_json" => data } }
    end
    history = read_history(@path)
    out, = capture_io do
      replace_method(IO, :popen, ->(command, *rest, **options, &block) { command == "pbcopy" ? block.call(StringIO.new) : `#{[*command].map { |part| part.gsub(/[^\w\/.-]/) { |c| "\\#{c}" } }.join(" ")}` }) do
        generate_image(text: text, apikey: "k", model: "gpt-image-2.5-flare", max_characters: 1000, image_size: "auto", quality: "low",
                       background: "auto", moderation: "auto", debug: false, api_base: "http://127.0.0.1:1", streaming: streaming,
                       source_image: source, chat: { path: @path, history: history, continues: continues, **chat })
      end
    end
    out
  ensure
    self.class.send(:define_method, request, original)
  end

  def test_an_image_starts_a_chat_of_its_own
    write_chat([{ "role" => "user", "content" => "Earlier" }, { "role" => "assistant", "content" => "Answer" }])
    make(results: [image("one"), image("two")])
    system, question, answer = chat["messages"]
    assert_equal({ "role" => "system", "content" => "Be brief." }, system)
    assert_equal "An apple", question["content"][0]["text"]
    assert_equal 2, answer["images"].length
    answer["images"].each { |id| assert ChatAttachments.path(id, @cache), id }
    assert_equal 3, chat["messages"].length
    assert_equal({ "model" => "gpt-image-2.5-flare", "size" => "auto", "quality" => "low", "background" => "auto", "moderation" => "auto" },
                 chat["image_options"])
  end

  def test_a_new_chat_may_find_the_file_emptied_for_it
    write_chat([{ "role" => "user", "content" => "Earlier" }])
    make(starts: true, meanwhile: -> { File.write(@path, "{}") })
    assert_equal "An apple", chat["messages"][1]["content"][0]["text"]
  end

  def test_a_chat_cleared_while_waiting_stays_empty
    write_chat([{ "role" => "user", "content" => "Earlier" }])
    make(meanwhile: -> { File.write(@path, "") })
    assert_equal "", File.read(@path)
    make(starts: true, meanwhile: -> { File.write(@path, "") })
    assert_equal "", File.read(@path)
  end

  def test_the_switches_on_the_page_are_kept
    write_chat([{ "role" => "user", "content" => "Hello" }], web_search: false, create_images: true)
    make(continues: true, tools: ["web"])
    assert_equal [true, false], chat.values_at("web_search", "create_images")
  end

  def test_images_that_arrive_are_kept_when_another_does_not
    make(results: [image, "", nil])
    assert_equal 1, chat["messages"].last["images"].length
    assert_match(/2 of 3/, NOTES.join)
  end

  def test_data_that_is_not_a_complete_image_is_not_kept
    png = image.unpack1("m0")
    damaged = png.sub("Title".b, "Other".b)
    parts = ["abc", png[0..-2], png[0, 40], damaged, "\x89PNG\r\n\x1A\nIEND\xAEB`\x82", "\xFF\xD8\xFF", "RIFF\0\0\0\0WEBP"].map { |data| [data.b].pack("m0") }
    make(results: [image, *parts, "YWJj!!!"])
    assert_equal 1, chat["messages"].last["images"].length
    assert_equal "png", image_type(File.binread(ICON))
  end

  def test_the_chat_has_the_images_before_they_are_copied_elsewhere
    replace_method(SaveFolder, :copy_images, ->(*) { raise SignalException, "TERM" }) do
      assert_raises(SignalException) { make }
    end
    assert_equal 1, chat["messages"].last["images"].length
  end

  def test_the_chat_has_the_images_when_the_user_is_told_of_a_missing_one
    notify = method(:_notify)
    self.class.send(:define_method, :_notify) { |*| raise SignalException, "TERM" }
    assert_raises(SignalException) { make(results: [image, ""]) }
    assert_equal 1, chat["messages"].last["images"].length
  ensure
    self.class.send(:define_method, :_notify, notify)
  end

  def test_an_image_that_cannot_be_saved_does_not_lose_the_others
    add = ChatAttachments.method(:add_image)
    count = 0
    failing = ->(*arguments) { (count += 1) == 2 ? raise(Errno::ENOSPC) : add.call(*arguments) }
    replace_method(ChatAttachments, :add_image, failing) { make(results: [image("one"), image("two"), image("three")]) }
    assert_equal 2, chat["messages"].last["images"].length
  end

  def test_images_received_before_cancel_are_not_lost
    kept = nil
    items = [{ "b64_json" => image }, Class.new { def [](_); raise SignalException, "TERM"; end }.new]
    replace_method(IO, :popen, ->(*, &block) { block.call(kept = StringIO.new) }) do
      assert_raises(SignalException) { keep_images(items, @cache) }
    end
    assert File.file?(kept.string)
    assert_match(/clipboard/, NOTES.join)
  end

  def node(uid)
    JSON.parse(`plutil -convert json -o - "#{File.join(ALFRED_WORKFLOW_DIR, "info.plist")}"`)["objects"].find { |object| object["uid"].start_with?(uid) }["config"]
  end

  # `Stream output` is about requests from Alfred.
  def test_images_from_the_web_ui_do_not_depend_on_stream_output
    assert_equal({ "mode" => "image", "streaming" => "1" }, node("0CD1BA64")["variables"])
  end

  def edit_message(shown)
    script = node("6DB9C9A1")["script"]
    IO.popen([{ "last_message" => "#{shown}draft:x" }, RbConfig.ruby, "-e", script, @path, { chdir: ALFRED_WORKFLOW_DIR }], &:read)
  end

  def test_edit_message_changes_only_the_chat_on_the_page
    write_chat([{ "role" => "user", "content" => "Hello" }, { "role" => "assistant", "content" => "Hi" }])
    assert_includes edit_message("chat:1-2-3|"), "The chat has changed"
    assert_equal 2, chat["messages"].length
    refute_includes edit_message("chat:#{conversation_version(@path)}|"), "The chat has changed"
    assert_empty chat["messages"]
  end

  def test_no_image_is_an_error_and_not_a_turn
    error = nil
    out, = capture_io { error = assert_raises(SystemExit) { make(results: ["!!!"]) } }
    refute error.success?
    refute File.exist?(@path), out
  end

  def test_the_chat_keeps_the_image_that_was_sent
    path = File.join(@cache, "picked.png")
    FileUtils.cp(ICON, path)
    make(source: path, meanwhile: -> { File.write(path, "another") })
    question = chat["messages"][1]
    assert_equal "edit", question["direct_image"]
    assert_equal File.binread(ICON), File.binread(ChatAttachments.path(question["image_id"], @cache))
  end

  def test_an_edit_goes_on_with_the_chat
    FileUtils.cp(ICON, File.join(@cache, OLD))
    write_chat([{ "role" => "user", "content" => "Draw an apple" }, { "role" => "assistant", "content" => "", "images" => [OLD] }],
               web_search: true, edit_attachment: { "path" => "x" })
    make(text: "Make it blue", continues: true, source: File.join(@cache, OLD))
    assert_equal ["Draw an apple", "Make it blue"], [chat["messages"][0]["content"], chat["messages"][2]["content"][0]["text"]]
    assert_equal true, chat["web_search"]
    refute chat.key?("edit_attachment")
    refute chat["messages"][2].key?("image_id"), "the image right above is not shown again"
    refute_equal OLD, chat["messages"][3]["images"][0]
    assert_equal chat["messages"][3]["images"][0], ChatAttachments.latest_image(chat["messages"])
  end

  def test_an_image_from_elsewhere_is_kept_with_the_question
    make(source: ICON)
    id = chat["messages"][1]["image_id"]
    assert_equal File.binread(ICON), File.binread(ChatAttachments.path(id, @cache))
  end

  def test_nothing_is_made_when_the_image_to_edit_is_gone
    asked = false
    out, = capture_io { assert_raises(SystemExit) { make(source: File.join(@cache, "gone.png"), meanwhile: -> { asked = true }) } }
    refute asked
    refute File.exist?(@path), out
  end

  def test_a_chat_that_was_replaced_is_left_alone
    write_chat([{ "role" => "user", "content" => "Mine" }])
    make(continues: true, meanwhile: -> { write_chat([{ "role" => "user", "content" => "Another chat" }]) })
    assert_equal ["Another chat"], chat["messages"].map { |message| message["content"] }
    assert_match(/replaced/, NOTES.join)
  end

  def test_large_type_shows_the_paths_and_leaves_the_chat_alone
    write_chat([{ "role" => "user", "content" => "Mine" }])
    out = make(streaming: "0")
    assert_match(/\AAn apple\n\n#{Regexp.escape(@cache)}\/\h{8}-[\h-]+\.png$/, out)
    assert_equal 1, chat["messages"].length
  end

  def test_the_page_shows_the_prompt_as_text
    make(text: "<img src=x onerror=alert(1)>")
    html = chat_page_body("", @path)
    assert_includes html, "&lt;img src=x"
    refute_includes html, "<img src=x"
    assert_includes html, "class=\"generated-image\"><a href=\"/images/"
  end

  def test_an_exported_chat_comes_back_with_its_image_settings
    make
    copy = File.join(@cache, "copy.json")
    assert ChatImport.import(@path, copy)
    assert_equal chat.values_at("messages", "image_options"), JSON.parse(File.read(copy)).values_at("messages", "image_options")
  end

  def test_unknown_image_settings_are_not_imported
    [{ "model" => "no-such-model" }, { "model" => "gpt-image-2.5-flare", "size" => "'><script>" }, { "model" => "gpt-image-2.5-flare", "size" => "000x000", "quality" => "low", "background" => "auto", "moderation" => "auto" }, "text"].each do |options|
      write_chat([{ "role" => "user", "content" => "Hello" }], image_options: options)
      copy = File.join(@cache, "copy.json")
      assert ChatImport.import(@path, copy)
      refute JSON.parse(File.read(copy)).key?("image_options"), options.inspect
    end
  end
end
