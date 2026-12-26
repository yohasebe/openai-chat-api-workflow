# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'json'
require 'net/http'

require_relative "workflow_dir"

# Set cache dir for tests
ENV["alfred_workflow_cache"] ||= Dir.tmpdir

require File.join(ALFRED_WORKFLOW_DIR, "openai_tts")

class TestSpeechSynthesis < Minitest::Test
  TEXT = "Alfred is a productivity application for macOS."

  # Replaces the HTTP request with a canned Chat Completions response.
  def with_response(status, body)
    response = Net::HTTPResponse::CODE_TO_OBJ[status.to_s].new("1.1", status.to_s, "")
    response.instance_variable_set(:@body, body.to_json)
    response.instance_variable_set(:@read, true)
    original = SpeechSynthesis.method(:post)
    SpeechSynthesis.define_singleton_method(:post) { |_key, _body| response }
    yield
  ensure
    SpeechSynthesis.define_singleton_method(:post, original)
    SpeechSynthesis.singleton_class.send(:private, :post)
  end

  def audio_reply(transcript, data = "fake mp3 bytes", finish: "stop", encoded: nil)
    audio = { "data" => encoded || [data].pack("m0"), "transcript" => transcript }
    { "choices" => [{ "finish_reason" => finish, "message" => { "audio" => audio } }] }
  end

  LONG = ("The workflow sends your questions to OpenAI and shows the answers. " * 12).strip

  def test_text_follows_the_label_line
    body = SpeechSynthesis.request_body(text: "Hi.")
    assert_equal "#{SpeechSynthesis::LABEL}\nHi.", body["messages"].last["content"]
    assert_includes body["messages"].first["content"], SpeechSynthesis::LABEL
  end

  def test_requests_mp3_audio
    body = SpeechSynthesis.request_body(text: TEXT)
    assert_equal ["text", "audio"], body["modalities"]
    assert_equal "mp3", body.dig("audio", "format")
  end

  def test_retired_model_and_voice_fall_back_to_defaults
    body = SpeechSynthesis.request_body(text: TEXT, model: "tts-1-hd", voice: "no-such-voice")
    assert_equal ModelConfig::DEFAULT_TTS_MODEL, body["model"]
    assert_equal ModelConfig::DEFAULT_TTS_VOICE, body.dig("audio", "voice")
  end

  def test_valid_voice_is_kept
    voice = ModelConfig::TTS_VOICES.last
    assert_equal voice, SpeechSynthesis.request_body(text: TEXT, voice: voice).dig("audio", "voice")
  end

  def test_speaking_style_is_added_to_the_instructions
    assert_includes SpeechSynthesis.instructions("Speak calmly."), "Speaking style: Speak calmly."
    refute_includes SpeechSynthesis.instructions("  "), "Speaking style"
  end

  def test_faithful_reading_matches
    assert SpeechSynthesis.matches?(TEXT, TEXT.downcase.delete("."))
  end

  def test_markdown_marks_and_emoji_are_ignored
    assert SpeechSynthesis.matches?("## Summary\n- **Fast** answers 🚀", "Summary. Fast answers.")
  end

  def test_reply_instead_of_reading_does_not_match
    refute SpeechSynthesis.matches?("Hi.", "Hi there! How can I help you today?")
  end

  def test_added_sentence_does_not_match
    refute SpeechSynthesis.matches?(TEXT, "Okay, let me read that out as requested. #{TEXT}")
  end

  def test_missing_transcript_does_not_match
    refute SpeechSynthesis.matches?("A", nil)
    refute SpeechSynthesis.matches?(TEXT, "")
  end

  def test_single_character_must_be_read_as_it_is
    assert SpeechSynthesis.matches?("A", "a.")
    refute SpeechSynthesis.matches?("A", "B")
  end

  def test_full_width_characters_match_their_plain_form
    assert SpeechSynthesis.matches?("１２３ ＡＢＣ", "123 abc")
  end

  def test_sentence_added_to_a_long_text_does_not_match
    refute SpeechSynthesis.matches?(LONG, "Sure, here is the text you asked me to read. #{LONG}")
    refute SpeechSynthesis.matches?(LONG, "#{LONG} I hope that helps, let me know if you need more.")
  end

  def test_long_text_with_its_ending_cut_off_does_not_match
    refute SpeechSynthesis.matches?("#{LONG} Finally, it reads answers aloud.", LONG)
  end

  def test_playback_rate_stays_within_the_setting_range
    assert_equal 1.5, SpeechSynthesis.playback_rate("1.5")
    assert_equal SpeechSynthesis::MAX_RATE, SpeechSynthesis.playback_rate("10")
    assert_equal SpeechSynthesis::MIN_RATE, SpeechSynthesis.playback_rate("0.1")
    assert_equal 1.0, SpeechSynthesis.playback_rate("")
  end

  def test_matching_speech_is_written
    Dir.mktmpdir do |dir|
      path = File.join(dir, "out.mp3")
      with_response(200, audio_reply(TEXT, "abc")) do
        SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: path)
      end
      assert_equal "abc", File.binread(path)
    end
  end

  def test_mismatched_speech_is_refused_and_not_written
    Dir.mktmpdir do |dir|
      path = File.join(dir, "out.mp3")
      with_response(200, audio_reply("Here is a joke about cats.")) do
        error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: path) }
        assert_includes error.message, "did not match"
      end
      refute File.exist?(path)
    end
  end

  def test_api_error_message_is_passed_on
    with_response(400, { "error" => { "message" => "Invalid value: 'voice'." } }) do
      error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: "unused") }
      assert_equal "Invalid value: 'voice'.", error.message
    end
  end

  def test_reading_cut_short_by_the_output_limit_is_refused
    with_response(200, audio_reply(TEXT, finish: "length")) do
      error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: "unused") }
      assert_includes error.message, "too long"
    end
  end

  def test_empty_or_unreadable_audio_is_refused
    with_response(200, audio_reply(TEXT, "")) do
      assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: "unused") }
    end
    with_response(200, audio_reply(TEXT, encoded: "not base64 !!")) do
      assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: "unused") }
    end
  end

  # Answers each request with what the block returns for the text asked for.
  def with_reader
    original = SpeechSynthesis.method(:post)
    SpeechSynthesis.define_singleton_method(:post) do |_key, body|
      response = Net::HTTPOK.new("1.1", "200", "")
      response.instance_variable_set(:@body, yield(body["messages"].last["content"].delete_prefix("Text to read:\n")).to_json)
      response.instance_variable_set(:@read, true)
      response
    end
    Dir.mktmpdir { |dir| return SpeechSynthesis.synthesize(apikey: "k", text: @text, path: File.join(dir, "x.mp3")) && File.binread(File.join(dir, "x.mp3")) }
  ensure
    SpeechSynthesis.define_singleton_method(:post, original)
    SpeechSynthesis.singleton_class.send(:private, :post)
  end

  NUMBERED = (1..30).map { |n| "This is sentence number #{n} of the long text." }.join(" ")

  def test_long_text_is_cut_between_sentences_and_nothing_is_lost
    ["#{NUMBERED}\n\n---\n\nThe end.", "これは長い文章です。" * 60, "no sentence end " * 60, "a\n" * 400, "\n\n#{NUMBERED}"].each do |text|
      assert_equal text, SpeechSynthesis.split(text).join
    end
    pieces = SpeechSynthesis.split(NUMBERED)
    assert_operator pieces.length, :>, 1
    pieces.each { |piece| assert_match(/text\.\s*\z/, piece) }
    assert_equal [TEXT], SpeechSynthesis.split(TEXT)
  end

  def test_pieces_are_joined_in_order
    @text = NUMBERED
    joined = with_reader do |piece|
      sleep 0.02 if piece.include?("number 1 ")
      audio_reply(piece, piece)
    end
    assert_equal NUMBERED, joined
  end

  def test_one_piece_answered_instead_of_read_is_refused
    @text = (1..200).map { |n| "This is sentence number #{n} of the long text." }.join(" ")
    pieces = SpeechSynthesis.split(@text)
    reply = pieces.map { |piece| piece == pieces[5] ? "Sure! Here is a joke about cats." : piece }.join
    assert SpeechSynthesis.matches?(@text, reply), "too small a part to show in the whole"
    error = assert_raises(SpeechSynthesis::Error) do
      with_reader { |piece| audio_reply(piece == pieces[5] ? "Sure! Here is a joke about cats." : piece) }
    end
    assert_includes error.message, "did not match"
  end

  def test_a_failed_piece_stops_the_rest
    @text = (1..200).map { |n| "This is sentence number #{n} of the long text." }.join(" ")
    asked = Queue.new
    assert_raises(SpeechSynthesis::Error) do
      with_reader do |piece|
        asked << piece
        raise SpeechSynthesis::Error, "Could not reach OpenAI."
      end
    end
    assert_operator asked.size, :<=, SpeechSynthesis::MAX_PARALLEL
  end

  # MPEG-2 Layer III, 64 kbit/s at 24 kHz: 192 bytes a frame.
  def test_joined_speech_has_no_length_of_a_single_piece
    frame = ->(content) { "\xFF\xF3\x84\xC4".b + content.b.ljust(188, "\0") }
    tag = "ID3\x04\0\0\0\0\0\x0A".b + "x" * 10
    assert_equal frame["sound"], SpeechSynthesis.mp3_frames(tag + frame["....Info"] + frame["sound"])
    assert_equal frame["sound"], SpeechSynthesis.mp3_frames(frame["sound"])
    assert_equal "not mp3", SpeechSynthesis.mp3_frames("not mp3")
  end

  def test_network_failure_becomes_a_plain_message
    original = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) { |*_args, **_opts| raise SocketError, "getaddrinfo failed" }
    error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: "unused") }
    assert_equal "Could not reach OpenAI.", error.message
  ensure
    Net::HTTP.define_singleton_method(:start, original)
  end

  def test_empty_text_is_refused_before_any_request
    assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: "  ", path: "unused") }
    assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: "😀 ✨", path: "unused") }
  end

  def test_tts_speak_is_defined
    assert method(:tts_speak)
  end
end
