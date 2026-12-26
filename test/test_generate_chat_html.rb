# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'json'
require 'fileutils'

require_relative "workflow_dir"

require File.join(ALFRED_WORKFLOW_DIR, "generate_chat_html")

class TestBuildChatHtml < Minitest::Test
  def setup
    @tmpdir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@tmpdir)
  end

  def write_json(data)
    path = File.join(@tmpdir, "data.json")
    File.write(path, JSON.generate(data))
    path
  end

  # --- nil / empty cases ---

  def test_nil_path_returns_nil
    assert_nil build_chat_html(nil)
  end

  def test_missing_file_returns_nil
    assert_nil build_chat_html(File.join(@tmpdir, "nonexistent.json"))
  end

  def test_empty_file_returns_nil
    path = File.join(@tmpdir, "empty.json")
    File.write(path, "")
    assert_nil build_chat_html(path)
  end

  def test_empty_messages_array
    json_path = write_json({ "model" => "gpt-5.4", "messages" => [] })
    result = build_chat_html(json_path)
    assert_kind_of Hash, result
    refute_includes result[:html], "message user"
    refute_includes result[:html], "message assistant"
  end

  # --- system messages skipped ---

  def test_system_message_skipped
    json_path = write_json({
      "messages" => [
        { "role" => "system", "content" => "You are a helpful assistant." }
      ]
    })
    result = build_chat_html(json_path)
    # System messages should not appear as visible message divs
    refute_includes result[:html], "message system"
    refute_includes result[:html], '<div class="message system">'
  end

  # --- user messages ---

  def test_user_message_string_content
    json_path = write_json({
      "messages" => [
        { "role" => "user", "content" => "What is Ruby?" }
      ]
    })
    result = build_chat_html(json_path)
    assert_includes result[:html], "message user"
    assert_includes result[:html], "<pre>"
    assert_includes result[:html], "What is Ruby?"
  end

  def test_user_message_array_content
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => [
            { "type" => "text", "text" => "Describe this image" },
            { "type" => "image", "image_url" => { "url" => "data:image/png;base64,abc" } }
          ]
        }
      ]
    })
    result = build_chat_html(json_path)
    assert_includes result[:html], "Describe this image"
  end

  # --- assistant messages ---

  def test_assistant_message_markdown_raw
    json_path = write_json({
      "messages" => [
        { "role" => "assistant", "content" => "# Title\n\n**bold** text" }
      ]
    })
    result = build_chat_html(json_path)
    assert_includes result[:html], "message assistant"
    assert_includes result[:html], "markdown-raw"
    assert_includes result[:html], "# Title"
    assert_includes result[:html], "**bold** text"
  end

  # --- image handling ---

  def test_image_preview_for_jpg
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => [{ "type" => "text", "text" => "Look" }],
          "image_id" => "photo.jpg"
        }
      ]
    })
    File.write(File.join(@tmpdir, "photo.jpg"), "jpg")
    result = build_chat_html(json_path)
    assert_includes result[:html], "message image"
    assert_includes result[:html], "/images/photo.jpg"
  end

  def test_missing_image_gets_a_note_instead_of_a_picture
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => [{ "type" => "text", "text" => "Look" }],
          "image_id" => "elsewhere.jpg"
        }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "<img"
    assert_includes result[:html], "not available on this Mac"
  end

  def test_image_outside_the_cache_is_not_served
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => [{ "type" => "text", "text" => "Look" }],
          "image_id" => "../data.json.jpg"
        }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "<img"
  end

  def test_image_preview_for_png
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => [{ "type" => "text", "text" => "See" }],
          "image_id" => "SCREEN.PNG"
        }
      ]
    })
    File.write(File.join(@tmpdir, "SCREEN.PNG"), "png")
    result = build_chat_html(json_path)
    assert_includes result[:html], "message image"
  end

  def test_pdf_excluded_from_image_preview
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => [{ "type" => "text", "text" => "Read this" }],
          "image_id" => "doc.pdf"
        }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "message image"
  end

  def test_null_image_id_ignored
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => "hello",
          "image_id" => "null"
        }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "message image"
  end

  # --- multiple messages ---

  def test_multiple_exchanges
    json_path = write_json({
      "messages" => [
        { "role" => "system", "content" => "You are helpful." },
        { "role" => "user", "content" => "First question" },
        { "role" => "assistant", "content" => "First answer" },
        { "role" => "user", "content" => "Second question" },
        { "role" => "assistant", "content" => "Second answer" }
      ]
    })
    result = build_chat_html(json_path)

    # System message should be skipped
    refute_includes result[:html], "message system"

    # All user and assistant messages should be present
    assert_includes result[:html], "First question"
    assert_includes result[:html], "First answer"
    assert_includes result[:html], "Second question"
    assert_includes result[:html], "Second answer"
  end

  # --- HTML escaping ---

  def test_html_escaping_in_user_content
    json_path = write_json({
      "messages" => [
        { "role" => "user", "content" => "<script>alert('xss')</script>" }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "<script>alert"
    assert_includes result[:html], "&lt;script&gt;"
  end

  def test_html_escaping_in_assistant_content
    json_path = write_json({
      "messages" => [
        { "role" => "assistant", "content" => "<img onerror=alert(1)>" }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "<img onerror"
    assert_includes result[:html], "&lt;img onerror"
  end

  def test_html_escaping_in_image_id
    json_path = write_json({
      "messages" => [
        {
          "role" => "user",
          "content" => "test",
          "image_id" => "x\"><script>alert(1)</script>.jpg"
        }
      ]
    })
    result = build_chat_html(json_path)
    refute_includes result[:html], "<script>alert"
  end

  # --- chat page body ---

  def two_turns
    write_json({
      "messages" => [
        { "role" => "system", "content" => "sys" },
        { "role" => "user", "content" => "first question" },
        { "role" => "assistant", "content" => "first answer" },
        { "role" => "user", "content" => "second question" },
        { "role" => "assistant", "content" => "second answer" }
      ]
    })
  end

  def latest_turn
    "<div class='message user'><pre>second question</pre></div>\n<div class='message assistant'><div class='markdown-raw'>second answer</div></div>"
  end

  def test_page_body_shows_every_turn_in_order
    body = chat_page_body(latest_turn, two_turns)
    assert_operator body.index("first question"), :<, body.index("first answer")
    assert_operator body.index("first answer"), :<, body.index("second question")
    assert_equal 1, body.scan("second answer").size
  end

  def test_failed_turn_shows_only_its_error_box_below_the_conversation
    error = format_error_html(title: "API error", message: "Rate limit")
    failed = "#{error}<div class='message user'><pre>failed question</pre></div>"
    body = chat_page_body(failed, two_turns)
    assert_operator body.index("second answer"), :<, body.index(error)
    refute_includes body, "failed question"
  end

  def test_page_body_without_saved_messages_uses_the_results
    empty = File.join(@tmpdir, "empty.json")
    File.write(empty, "")
    assert_equal latest_turn, chat_page_body(latest_turn, empty)
    none = write_json({ "messages" => [{ "role" => "system", "content" => "sys" }] })
    assert_equal latest_turn, chat_page_body(latest_turn, none)
  end

  def test_error_boxes_are_found_in_script_output
    first = format_error_html(title: "API error", message: "a", debug_info: "trace")
    second = format_error_html(title: "Incomplete response", status: 400, request_id: "req_1")
    output = "#{first}<div class='message user'><pre>q</pre></div>\n#{second}"
    assert_equal [first, second], error_boxes(output)
    assert_empty error_boxes("<div class='message assistant'>answer</div>")
    assert_empty error_boxes(nil)
  end
end
