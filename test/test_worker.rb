# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "tmpdir"

require_relative "workflow_dir"

# One request runs at a time, and only the workflow's own process is stopped.
class TestWorker < Minitest::Test
  def setup
    @cache = File.realpath(Dir.mktmpdir)
    @pids = []
  end

  def teardown
    @pids.each do |pid|
      Process.kill("KILL", pid) rescue nil
      Process.wait(pid) rescue nil
    end
    FileUtils.rm_rf(@cache)
  end

  def ruby(code, wait: true)
    env = { "alfred_workflow_cache" => @cache }
    return IO.popen(env, ["/usr/bin/ruby", "-e", code], chdir: ALFRED_WORKFLOW_DIR, &:read) if wait

    pid = spawn(env, "/usr/bin/ruby", "-e", code, chdir: ALFRED_WORKFLOW_DIR)
    @pids << pid
    pid
  end

  def start_worker
    ready = File.join(@cache, "ready")
    FileUtils.rm_f(ready)
    pid = ruby("require './write_pid'; File.write(#{ready.dump}, ''); sleep 30", wait: false)
    sleep 0.01 until File.exist?(ready)
    pid
  end

  def ended?(pid)
    200.times do
      return true if Process.wait(pid, Process::WNOHANG)

      sleep 0.01
    end
    false
  end

  def test_a_new_request_stops_the_one_before
    first = start_worker
    second = start_worker
    assert ended?(first)
    assert_nil Process.wait(second, Process::WNOHANG)
    ruby("require './worker'; Worker.stop")
    assert ended?(second)
  end

  def test_requests_started_together_leave_one_running
    6.times { ruby("require './write_pid'; sleep 30", wait: false) }
    started = @pids.dup
    200.times do
      started.reject! { |pid| Process.wait(pid, Process::WNOHANG) }
      break if started.size == 1

      sleep 0.02
    end
    assert_equal 1, started.size
    assert_equal started.first.to_s, ruby("require './worker'; print Worker.pid")
    ruby("require './worker'; Worker.stop")
    assert ended?(started.first)
  end

  def test_an_id_left_behind_is_not_signalled
    bystander = spawn("sleep", "30")
    @pids << bystander
    [bystander.to_s, "0", ""].each do |content|
      File.write(File.join(@cache, "pid"), content)
      assert_equal "nil", ruby("require './worker'; Worker.stop; print Worker.pid.inspect")
    end
    sleep 0.1
    assert_nil Process.wait(bystander, Process::WNOHANG)
  end

  def test_a_lock_does_not_touch_what_a_link_leads_to
    target = File.join(@cache, "kept")
    File.write(target, "x")
    File.symlink(target, File.join(@cache, "pid.lock"))
    IO.popen({ "alfred_workflow_cache" => @cache }, ["/usr/bin/ruby", "-e", "require './write_pid'"], chdir: ALFRED_WORKFLOW_DIR, err: File::NULL, &:read)
    assert_equal "x", File.read(target)
  end

  def test_asking_twice_does_not_make_a_finished_request_look_alive
    path = File.join(@cache, "pid")
    File.write(path, "12345")
    File.open(path) do |file|
      file.flock(File::LOCK_SH)
      assert_equal "nil", ruby("require './worker'; print Worker.pid.inspect")
    end
  end

  def test_cleanup_keeps_what_a_request_is_using
    old = File.join(@cache, "before.png")
    File.write(old, "x")
    File.utime(Time.now - 60, Time.now - 60, old)
    start_worker
    current = File.join(@cache, "during.png")
    File.write(current, "x")
    ruby("require './cache_cleanup'; auto_cleanup(max_age_days: 0)")
    refute File.exist?(old)
    assert File.exist?(current)
  end
end

# What the user types reaches the scripts as an argument. Inside a script it
# would be read as part of the program.
class TestScriptArguments < Minitest::Test
  PLIST = JSON.parse(`plutil -convert json -o - "#{File.join(ALFRED_WORKFLOW_DIR, "info.plist")}"`)

  def test_no_script_has_the_input_written_into_it
    found = PLIST["objects"].select { |object| object.dig("config", "script").to_s.include?("{query}") }
    assert_empty found.map { |object| object["uid"] }
  end

  def test_scripts_that_read_an_argument_are_given_one
    PLIST["objects"].each do |object|
      script = object.dig("config", "script").to_s
      next unless script =~ /ARGV\[0\]/

      assert_equal 1, object["config"]["scriptargtype"], object["uid"]
    end
  end

  def test_paths_are_not_accepted_through_an_address
    open_to_all = PLIST["objects"].select { |object| object.dig("config", "availableviaurlhandler") }
    refute_includes open_to_all.map { |object| object["config"]["triggerid"] }, "openai-whisper"
    refute_includes open_to_all.map { |object| object["config"]["triggerid"] }, "openai-whisper-query"
  end
end
