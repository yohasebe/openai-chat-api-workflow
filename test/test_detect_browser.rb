# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'json'

# Load the module under test
WORKFLOW_DIR = File.expand_path("../../", __FILE__)
require_relative "workflow_dir"

require File.join(ALFRED_WORKFLOW_DIR, "detect_browser")

class TestDetectBrowser < Minitest::Test
  def test_returns_string
    result = detect_default_browser
    assert_kind_of String, result
  end

  def test_returns_known_browser_or_false
    result = detect_default_browser
    # Should return a browser name or "false"
    refute_nil result
    refute result.empty?, "Result should not be empty"
  end

  def test_result_matches_duti_output
    # Compare with duti if available (regression test)
    duti_result = `duti -x html 2>/dev/null | awk 'NR==1'`.strip
    return if duti_result.empty? # duti not installed, skip

    our_result = detect_default_browser

    # duti returns "Google Chrome.app", ours returns "Google Chrome"
    duti_app_name = duti_result.sub(/\.app$/, "")
    assert_equal duti_app_name, our_result,
      "detect_default_browser should match duti output"
  end

  def test_output_does_not_contain_path
    result = detect_default_browser
    return if result == "false"

    refute result.include?("/"), "Result should be app name, not a path"
    refute result.end_with?(".app"), "Result should not end with .app"
  end

  def test_cli_output
    # Test when run as a script
    output = `ruby "#{File.join(ALFRED_WORKFLOW_DIR, 'detect_browser.rb')}" 2>/dev/null`.strip
    refute output.empty?
    assert_equal detect_default_browser, output
  end

  LS_PLIST = File.expand_path("~/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist")

  # Runs the detection with the cache folder set and resolve_default_browser
  # replaced, and reports what it returned and whether it resolved.
  def detect_with_cache(dir)
    resolved = false
    original = method(:resolve_default_browser)
    define_singleton_method(:resolve_default_browser) { |_path| resolved = true; "Resolved Browser" }
    old = ENV["alfred_workflow_cache"]
    ENV["alfred_workflow_cache"] = dir
    [detect_default_browser, resolved]
  ensure
    ENV["alfred_workflow_cache"] = old
    define_singleton_method(:resolve_default_browser, original)
  end

  def test_saved_name_is_used_while_settings_are_unchanged
    skip "no LaunchServices settings" unless File.exist?(LS_PLIST)
    Dir.mktmpdir do |dir|
      saved = File.join(dir, "default_browser.txt")
      File.write(saved, "Saved Browser")
      File.utime(Time.now, File.mtime(LS_PLIST) + 60, saved)
      assert_equal ["Saved Browser", false], detect_with_cache(dir)
    end
  end

  def test_name_is_resolved_and_saved_when_settings_are_newer
    skip "no LaunchServices settings" unless File.exist?(LS_PLIST)
    Dir.mktmpdir do |dir|
      saved = File.join(dir, "default_browser.txt")
      File.write(saved, "Old Browser")
      File.utime(Time.now, File.mtime(LS_PLIST) - 60, saved)
      assert_equal ["Resolved Browser", true], detect_with_cache(dir)
      assert_equal "Resolved Browser", File.read(saved)
    end
  end

  def test_unreadable_saved_name_is_resolved_again
    skip "no LaunchServices settings" unless File.exist?(LS_PLIST)
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, "default_browser.txt")) # reading it fails
      assert_equal ["Resolved Browser", true], detect_with_cache(dir)
    end
  end
end
