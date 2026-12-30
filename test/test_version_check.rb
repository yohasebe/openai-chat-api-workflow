# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"
require_relative "workflow_dir"
require File.join(ALFRED_WORKFLOW_DIR, "version_check")

class TestVersionCheck < Minitest::Test
  NOW = 1_000_000

  def setup
    @saved = ENV["alfred_workflow_cache"]
    @dir = ENV["alfred_workflow_cache"] = Dir.mktmpdir
    @file = File.join(@dir, "latest_version.json")
    @prefs = File.join(@dir, "prefs.plist")
    @fetch = VersionCheck.method(:fetch)
    @asked = 0
    turned("")
    answer { "6.6.0" }
  end

  def teardown
    replace_fetch(@fetch)
    ENV["alfred_workflow_cache"] = @saved
    FileUtils.rm_rf(@dir)
  end

  def replace_fetch(body)
    VersionCheck.singleton_class.send(:remove_method, :fetch)
    VersionCheck.define_singleton_method(:fetch, body)
  end

  def answer(&block)
    test = self
    replace_fetch(-> { test.instance_exec { @asked += 1 }; block.call })
  end

  def turned(setting)
    File.write(@prefs, %(<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>#{setting}</dict></plist>))
  end

  def latest(now = NOW)
    VersionCheck.latest(prefs: @prefs, clock: -> { now })
  end

  def test_the_number_is_asked_for_once_a_day
    assert_equal "6.6.0", latest
    answer { "6.7.0" }
    assert_equal "6.6.0", latest(NOW + VersionCheck::DAY - 1)
    assert_equal 1, @asked
    assert_equal "6.7.0", latest(NOW + VersionCheck::DAY)
    assert_equal 2, @asked
  end

  def test_pages_opened_together_ask_once
    answer { sleep 0.05; "6.6.0" }
    assert_equal ["6.6.0"], Array.new(5) { Thread.new { latest } }.map(&:value).uniq
    assert_equal 1, @asked
  end

  def test_a_request_that_failed_on_the_way_counts
    [-> { nil }, -> { raise Net::ReadTimeout }, -> { raise Errno::ECONNRESET }].each do |failure|
      FileUtils.rm_f(@file)
      @asked = 0
      answer(&failure)
      2.times { assert_nil latest }
      assert_equal 1, @asked
    end
  end

  def test_an_old_number_is_not_given_after_a_failure
    latest
    answer { nil }
    assert_nil latest(NOW + VersionCheck::DAY)
    assert_nil latest(NOW + VersionCheck::DAY + 1)
    assert_equal 2, @asked
  end

  def test_without_a_network_the_next_page_tries_again
    answer { raise VersionCheck::Offline }
    2.times { assert_nil latest }
    assert_equal 2, @asked
  end

  def test_only_a_missing_network_leaves_the_attempt_uncounted
    http = Object.new
    [[SocketError, VersionCheck::Offline], [Errno::ENETUNREACH, VersionCheck::Offline],
     [Errno::ECONNRESET, Errno::ECONNRESET], [Net::OpenTimeout, Net::OpenTimeout]].each do |raised, seen|
      http.define_singleton_method(:start) { raise raised }
      assert_raises(seen) { VersionCheck.connect(http) }
    end
  end

  def test_a_number_that_cannot_be_saved_is_not_asked_for_again
    file = @file
    answer { FileUtils.chmod(0o500, File.dirname(file)); "6.6.0" }
    assert_nil latest
    FileUtils.chmod(0o700, @dir)
    assert_nil latest
    assert_equal 1, @asked
  ensure
    FileUtils.chmod(0o700, @dir)
  end

  def test_the_setting_and_the_time_are_read_when_the_turn_comes
    times = [NOW, NOW + 1]
    answer { turned("<key>check_updates</key><false/>"); raise VersionCheck::Offline }
    first = Thread.new { VersionCheck.latest(prefs: @prefs, clock: -> { sleep 0.1; times.shift }) }
    sleep 0.05
    assert_nil VersionCheck.latest(prefs: @prefs, clock: -> { times.shift })
    first.join
    assert_equal [1, [NOW + 1]], [@asked, times]
  end

  def test_nothing_is_asked_when_the_setting_is_off
    ["<key>check_updates</key><false/>", "<key>check_updates</key><integer>0</integer>"].each do |off|
      turned(off)
      assert_nil latest
    end
    File.write(@prefs, "unreadable")
    assert_nil latest
    assert_equal 0, @asked
  end

  def test_an_attempt_that_cannot_be_noted_is_not_made
    Dir.mkdir(@file)
    assert_nil latest
    assert_equal 0, @asked
  end

  def test_a_damaged_file_or_a_time_to_come_is_replaced
    ["{x", "[]", %({"asked":#{NOW + 9_999},"version":"9.9.9"})].each do |content|
      File.write(@file, content)
      assert_equal "6.6.0", latest
    end
    assert_equal 3, @asked
    [123, "<b>", nil].each do |version|
      File.write(@file, JSON.generate("asked" => NOW, "version" => version))
      assert_nil latest
    end
    assert_equal 3, @asked
  end
end
