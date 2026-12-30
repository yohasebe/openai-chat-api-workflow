# frozen_string_literal: true

require 'minitest/autorun'
require 'fileutils'
require 'tmpdir'
require 'json'
require 'net/http'

require_relative "workflow_dir"

# Set cache dir for tests
ENV["alfred_workflow_cache"] ||= Dir.tmpdir

require File.join(ALFRED_WORKFLOW_DIR, "openai_tts")

class TestSpeechSynthesis < Minitest::Test
  TEXT = "Alfred is a productivity application for macOS."

  # MPEG-2 Layer III, 64 kbit/s at 24 kHz: 192 bytes a frame.
  def self.frame(content)
    "\xFF\xF3\x84\xC4".b + content.b.byteslice(0, 188).ljust(188, "\0")
  end
  SOUND = frame("sound")

  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "out.mp3")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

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

  def audio_reply(transcript, data = SOUND, finish: "stop", encoded: nil)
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
    with_response(200, audio_reply(TEXT)) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
    assert_equal SOUND, File.binread(@path)
    assert_equal [@path], Dir.glob("#{@dir}/*")
  end

  def test_mismatched_speech_is_refused_and_not_written
    with_response(200, audio_reply("Here is a joke about cats.")) do
      error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
      assert_includes error.message, "did not match"
    end
    refute File.exist?(@path)
  end

  def test_speech_that_does_not_match_is_made_once_more
    [["Sure! Here is a joke.", TEXT], ["Sure! Here is a joke."] * 3].each do |transcripts|
      @text = TEXT
      asked = 0
      read = -> { with_reader { |_piece| audio_reply(transcripts[(asked += 1) - 1]) } }
      transcripts.include?(TEXT) ? assert_equal(SOUND, read.call) : assert_raises(SpeechSynthesis::Error, &read)
      assert_equal 2, asked
      FileUtils.rm_f(@path)
    end
  end

  def test_api_error_message_is_passed_on
    with_response(400, { "error" => { "message" => "Invalid value: 'voice'." } }) do
      error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
      assert_equal "Invalid value: 'voice'.", error.message
    end
  end

  def test_an_invalid_key_is_reported_with_where_to_correct_it
    with_response(401, { "error" => { "code" => "invalid_api_key", "message" => "Incorrect API key provided: abc." } }) do
      error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
      assert_equal "Check your API key in Workflow settings", error.message
    end
  end

  def test_reading_cut_short_by_the_output_limit_is_refused
    with_response(200, audio_reply(TEXT, finish: "length")) do
      error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
      assert_includes error.message, "too long"
    end
  end

  def test_empty_or_unreadable_audio_is_refused
    unfinished = SOUND + SOUND.byteslice(0, 100)
    no_length = "\xFF\xF3\x04\xC4".b
    ["not mp3", SOUND.byteslice(0, 100), unfinished, no_length, self.class.frame("....Info")].each do |data|
      with_response(200, audio_reply(TEXT, data)) do
        assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
      end
    end
    refute File.exist?(@path)
    with_response(200, audio_reply(TEXT, "")) do
      assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
    end
    with_response(200, audio_reply(TEXT, encoded: "not base64 !!")) do
      assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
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
    SpeechSynthesis.synthesize(apikey: "k", text: @text, path: @path)
    File.binread(@path)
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
      audio_reply(piece, self.class.frame(piece))
    end
    assert_equal SpeechSynthesis.split(NUMBERED).map { |piece| self.class.frame(piece) }.join, joined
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

  def test_joined_speech_has_no_length_of_a_single_piece
    frame = self.class.method(:frame)
    tag = "ID3\x04\0\0\0\0\0\x0A".b + "x" * 10
    assert_equal frame["sound"], SpeechSynthesis.mp3_frames(tag + frame["....Info"] + frame["sound"])
    assert_equal frame["sound"], SpeechSynthesis.mp3_frames(frame["sound"])
    assert_equal "not mp3", SpeechSynthesis.mp3_frames("not mp3")
  end

  def test_network_failure_becomes_a_plain_message
    original = Net::HTTP.method(:start)
    Net::HTTP.define_singleton_method(:start) { |*_args, **_opts| raise SocketError, "getaddrinfo failed" }
    error = assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
    assert_equal "Could not reach OpenAI.", error.message
  ensure
    Net::HTTP.define_singleton_method(:start, original)
  end

  def test_empty_text_is_refused_before_any_request
    assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: "  ", path: @path) }
    assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: "😀 ✨", path: @path) }
  end

  def test_the_same_speech_asked_for_twice_is_made_once
    @text = TEXT
    asked = Queue.new
    with_reader do |piece|
      asked << piece
      if asked.size == 1
        @second = Thread.new { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
        sleep 0.1
      end
      audio_reply(piece)
    end
    @second.join
    assert_equal 1, asked.size
    assert_equal SOUND, File.binread(@path)
  end

  def test_a_tag_after_the_speech_is_accepted
    data = SOUND + "TAG".b + "x" * 125
    with_response(200, audio_reply(TEXT, data)) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
    assert_equal data, File.binread(@path)
  end

  def test_speech_that_failed_can_be_asked_for_again
    with_response(500, { "error" => { "message" => "Try again." } }) do
      assert_raises(SpeechSynthesis::Error) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
    end
    with_response(200, audio_reply(TEXT)) { SpeechSynthesis.synthesize(apikey: "k", text: TEXT, path: @path) }
    assert_equal SOUND, File.binread(@path)
  end

  def test_using_speech_keeps_it_from_the_cleanup
    refute SpeechSynthesis.cached?(@path)
    refute File.exist?(@path)
    File.binwrite(@path, SOUND)
    File.utime(Time.at(0), Time.at(0), @path)
    assert SpeechSynthesis.cached?(@path)
    assert_operator File.mtime(@path), :>, Time.now - 60
  end

  def test_speech_is_kept_apart_by_what_shapes_it
    base = { text: TEXT, voice: "alloy", model: nil, style: nil }
    paths = [base, base.merge(text: "#{TEXT}!"), base.merge(voice: "nova"), base.merge(style: "Slowly")].map do |options|
      SpeechSynthesis.cache_path("/cache", **options)
    end
    assert_equal 4, paths.uniq.length
    assert_equal paths.first, SpeechSynthesis.cache_path("/cache", text: TEXT)
  end

  def test_settings_changed_since_the_server_started_are_used
    Dir.mktmpdir do |dir|
      prefs = File.join(dir, "prefs.plist")
      File.write(prefs, <<~PLIST)
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>tts_voice</key><string>nova</string><key>tts_instructions</key><string>ゆっくり</string></dict></plist>
      PLIST
      assert_equal ["nova", "ゆっくり", ""], SpeechSynthesis.settings(prefs).values_at("tts_voice", "tts_instructions", "tts_speed")
    end
  end

  def test_the_web_ui_is_told_the_voice_and_automatic_reading
    Dir.mktmpdir do |dir|
      prefs = File.join(dir, "prefs.plist")
      { "<key>tts_voice</key><string>nova</string><key>speak</key><integer>1</integer>" => ["nova", true],
        "<key>speak</key><true/>" => [ModelConfig::DEFAULT_TTS_VOICE, true],
        "<key>tts_voice</key><string>unknown</string><key>speak</key><false/>" => [ModelConfig::DEFAULT_TTS_VOICE, false],
        "<key>apikey</key><string>secret</string>" => [ModelConfig::DEFAULT_TTS_VOICE, false] }.each do |saved, (voice, speak)|
        File.write(prefs, %(<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>#{saved}</dict></plist>))
        assert_equal({ "voice" => voice, "speak" => speak }, SpeechSynthesis.choices(prefs))
      end
    end
  end

  def test_settings_come_from_the_environment_when_there_is_no_file
    code = 'require "./utf8"; require "./speech_synthesis"; s = SpeechSynthesis.settings("absent.plist"); ' \
           'print SpeechSynthesis.request_body(text: "x", style: s["tts_instructions"]).to_json'
    env = { "LC_ALL" => "C", "LANG" => nil, "tts_instructions" => "ゆっくり" }
    out = IO.popen(env, ["/usr/bin/ruby", "-e", code], chdir: ALFRED_WORKFLOW_DIR, external_encoding: "UTF-8", &:read)
    assert_includes out, "ゆっくり"
  end

  def test_tts_speak_is_defined
    assert method(:tts_speak)
  end
end
