# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"

require_relative "workflow_dir"
require_relative "replace_method"

ENV["alfred_workflow_cache"] ||= Dir.mktmpdir
require File.join(ALFRED_WORKFLOW_DIR, "openai_image_generation")

# Reading an image that is to be edited.
class TestImageSource < Minitest::Test
  ICON = File.join(ALFRED_WORKFLOW_DIR, "icon.png")

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_any_file_name_is_only_a_name
    ["O'Brien.png", "a' ; touch ran ; '.png", "$(touch ran).png", "\"x\".png"].each do |name|
      path = File.join(@dir, name)
      FileUtils.cp(ICON, path)
      Dir.chdir(@dir) { assert_operator get_base64(path, 2000).length, :>, 100, name }
    end
    refute File.exist?(File.join(@dir, "ran"))
  end

  def test_a_large_image_is_made_smaller_and_nothing_is_left_behind
    large = File.join(@dir, "large.png")
    system("/usr/bin/sips", "-z", "2400", "2400", ICON, "--out", large, out: File::NULL, err: File::NULL)
    before = Dir.children(workflow_cache_dir).sort
    small = File.join(@dir, "small.png")
    File.binwrite(small, get_base64(large, 2000).unpack1("m0"))
    assert_operator IO.popen(["/usr/bin/sips", "-g", "pixelWidth", small], &:read)[/\d+\s*\z/].to_i, :<=, 2000
    assert_equal before, Dir.children(workflow_cache_dir).sort
  end

  def test_a_file_that_is_not_an_image_is_refused
    path = File.join(@dir, "text.png")
    File.write(path, "text")
    assert_raises(RuntimeError) { get_base64(path, 2000) }
  end

  def test_the_prompt_is_shown_as_text
    original = method(:send_query)
    self.class.send(:define_method, :send_query) { |**_| [{ "b64_json" => ["png"].pack("m0") }] }
    out, = capture_io do
      replace_method(IO, :popen, ->(*_, &block) { block.call(StringIO.new) }) do
        generate_image(text: "<img src=x onerror=alert(1)>", apikey: "k", model: nil, max_characters: 1000, image_size: "auto",
                       debug: false, api_base: "http://127.0.0.1:1", streaming: true)
      end
    end
    assert_includes out, "&lt;img src=x"
    refute_includes out, "<img src=x"
  ensure
    self.class.send(:define_method, :send_query, original)
  end
end
