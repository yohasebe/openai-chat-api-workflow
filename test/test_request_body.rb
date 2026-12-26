# frozen_string_literal: true

require 'minitest/autorun'
require 'json'
require 'tmpdir'
require 'fileutils'
require 'stringio'

require_relative "workflow_dir"

REQUEST_TEST_CACHE = Dir.mktmpdir
ENV["alfred_workflow_cache"] = REQUEST_TEST_CACHE
require File.join(ALFRED_WORKFLOW_DIR, "openai_chat_streaming")
require File.join(ALFRED_WORKFLOW_DIR, "generate_history_html")

# The request body is read from what the real code sends, not rebuilt here. An
# earlier version of this test copied the construction logic, so it kept
# passing when the code and the copy disagreed.
module CapturedRequest
  class << self
    attr_accessor :body
  end
end

class Net::HTTP
  # No connection is opened either: start would otherwise connect to the API
  # host before the stubbed request, and fail without a network.
  def start
    return yield(self) if block_given?

    self
  end

  def request(req, *_args)
    CapturedRequest.body = JSON.parse(req.body)
    reply = { "status" => "completed", "output" => [
      { "type" => "message", "role" => "assistant", "content" => [{ "type" => "output_text", "text" => "OK" }] }
    ] }.to_json
    response = Net::HTTPOK.new("1.1", "200", "OK")
    response.instance_variable_set(:@read, true)
    response.instance_variable_set(:@body, reply)
    block_given? ? yield(response) : response
  end
end

class IO
  class << self
    alias_method :_original_popen, :popen
    def popen(cmd, *args, &blk)
      return nil if cmd.to_s.include?("pbcopy")
      _original_popen(cmd, *args, &blk)
    end
  end
end

class TestRequestBody < Minitest::Test
  DATA_PATH = File.join(REQUEST_TEST_CACHE, "data.json")

  def setup
    File.delete(DATA_PATH) if File.exist?(DATA_PATH)
    CapturedRequest.body = nil
  end

  def send_query(model:, effort: :omit, mode: "general", history: nil)
    File.write(DATA_PATH, history.to_json) if history
    args = { mode: mode, text: "hello", apikey: "test-key", model: model, speak: false,
             max_characters: 10_000, timeout_sec: 30, api_base: "https://api.openai.com/v1", debug: false,
             memory_span: 20, silent: true, data_path: DATA_PATH }
    args[:reasoning_effort] = effort unless effort == :omit
    text_query(**args)
    CapturedRequest.body
  end

  def test_none_is_sent_explicitly
    body = send_query(model: "gpt-6-luna", effort: "none")
    assert_equal({ "effort" => "none" }, body["reasoning"],
                 "leaving reasoning out makes the API use medium, so none has to be sent")
  end

  def test_a_supported_effort_is_kept
    assert_equal "medium", send_query(model: "gpt-6-luna", effort: "medium").dig("reasoning", "effort")
  end

  def test_an_omitted_effort_becomes_the_models_lowest
    assert_equal "none", send_query(model: "gpt-6-luna").dig("reasoning", "effort")
    assert_equal "low", send_query(model: "gpt-6-astra").dig("reasoning", "effort")
  end

  def test_an_unsupported_effort_falls_back
    assert_equal "low", send_query(model: "gpt-6-astra", effort: "none").dig("reasoning", "effort")
    assert_equal "low", send_query(model: "gpt-6.1-sol", effort: "none").dig("reasoning", "effort")
  end

  def test_a_removed_model_falls_back_to_the_default
    body = send_query(model: "gpt-5-mini", effort: "minimal")
    assert_equal ModelConfig::DEFAULT_CHAT_MODEL, body["model"]
    assert_equal "none", body.dig("reasoning", "effort")
  end

  # A continued chat reads its saved model and effort back from data.json.
  # Those must not overwrite the values text_query has already checked.
  def test_saved_history_does_not_undo_the_checks
    history = { "model" => "gpt-5-mini", "reasoning_effort" => "minimal", "messages" => [
      { "role" => "system", "content" => "SYSTEM" },
      { "role" => "user", "content" => [{ "type" => "text", "text" => "earlier" }] },
      { "role" => "assistant", "content" => "answer" }
    ] }
    body = send_query(model: "gpt-6-astra", effort: "none", mode: "chat", history: history)
    assert_equal "gpt-6-astra", body["model"]
    assert_equal "low", body.dig("reasoning", "effort")
    assert_equal "SYSTEM", body["instructions"]
  end

  def test_new_and_imported_chats_omit_token_limits
    history = { "max_tokens" => 4000, "messages" => [
      { "role" => "system", "content" => "SYSTEM" }
    ] }
    [nil, history].each do |saved|
      body = send_query(model: ModelConfig::DEFAULT_CHAT_MODEL, mode: saved ? "chat" : "text", history: saved)
      refute body.key?("max_tokens")
      refute body.key?("max_output_tokens")
      assert_equal "SYSTEM", body["instructions"] if saved
      updated = JSON.parse(File.read(DATA_PATH))
      refute updated.key?("max_tokens")
      assert_equal "OK", updated["messages"].last["content"]
    end
  end

  def test_history_hides_the_old_limit_without_changing_the_file
    original = JSON.generate("max_tokens" => 4000, "model" => ModelConfig::DEFAULT_CHAT_MODEL, "messages" => [])
    File.write(DATA_PATH, original)
    settings = build_history_html(DATA_PATH)[:html][/<div id='params'>(.*?)<\/div>/m, 1]
    assert_includes settings, ModelConfig::DEFAULT_CHAT_MODEL
    refute_includes settings, "max_tokens"
    assert_equal original, File.read(DATA_PATH)
  end

  def test_truncation_and_store
    body = send_query(model: "gpt-6-luna", effort: "none")
    assert_equal "auto", body["truncation"]
    assert_equal false, body["store"]
    refute body.key?("context_management")
  end
end
