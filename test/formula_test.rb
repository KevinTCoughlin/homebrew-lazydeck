# frozen_string_literal: true

# Regression tests for the Lazydeck Homebrew formula.
# Run with: brew ruby test/formula_test.rb

require "fileutils"
require "open3"
require "tmpdir"

formula_path = Pathname.new(File.expand_path("../lazydeck.rb", __dir__))
klass = Formulary.load_formula_from_path("lazydeck", formula_path, flags: [], ignore_errors: false)
formula = klass.new("lazydeck", formula_path, :stable)

failures = []

def check(name, condition, message, failures)
  if condition
    puts "PASS: #{name}"
  else
    warn "FAIL: #{name} -- #{message}"
    failures << name
  end
end

expected_path = formula.service.std_service_path_env
plist = formula.service.to_plist
systemd = formula.service.to_systemd_unit

check(
  "launchd plist sets PATH including Homebrew bin",
  plist.include?("<key>EnvironmentVariables</key>") &&
    plist.include?("<key>PATH</key>") &&
    plist.include?("<string>#{expected_path}</string>"),
  "expected launchd plist EnvironmentVariables.PATH to be #{expected_path.inspect}\n#{plist}",
  failures,
)

check(
  "systemd unit sets PATH including Homebrew bin",
  systemd.include?(%(Environment="PATH=#{expected_path}")),
  "expected systemd unit to include Environment=\"PATH=#{expected_path}\"\n#{systemd}",
  failures,
)

Dir.mktmpdir("lazydeck-formula-test-") do |tmp|
  root = Pathname.new(tmp)
  stage = root/"stage"
  prefix = root/"prefix"
  var_dir = root/"var"
  (stage/"python").mkpath
  (stage/"python/cli.py").write("print('ok')\n")
  (stage/"lazydeck").write(<<~SH)
    #!/bin/sh
    printf 'LAZYDECK_UV=%s\n' "${LAZYDECK_UV:-}"
    printf 'LAZYDECK_PYTHON_DIR=%s\n' "${LAZYDECK_PYTHON_DIR:-}"
    printf 'UV_PROJECT_ENVIRONMENT=%s\n' "${UV_PROJECT_ENVIRONMENT:-}"
  SH
  FileUtils.chmod(0o755, stage/"lazydeck")

  # Redirect prefix/var to temp paths so install runs hermetically.
  formula.define_singleton_method(:prefix) { prefix }
  formula.define_singleton_method(:var) { var_dir }

  prefix.mkpath
  Pathname.activate_extensions!
  Dir.chdir(stage) { formula.install }
  wrapper = prefix/"bin/lazydeck"
  FileUtils.chmod(0o755, wrapper)

  minimal_env = {
    "PATH" => "/usr/bin:/bin:/usr/sbin:/sbin",
    "LAZYDECK_UV" => nil,
  }
  out, err, status = Open3.capture3(minimal_env, wrapper.to_s, "serve")
  expected_uv = "#{Formula["uv"].opt_bin}/uv"

  check(
    "wrapper runs cleanly under minimal launchd PATH",
    status.success?,
    "exit=#{status.exitstatus} stderr=#{err.inspect}",
    failures,
  )
  check(
    "wrapper defaults LAZYDECK_UV to Homebrew uv formula binary",
    out.include?("LAZYDECK_UV=#{expected_uv}\n"),
    "expected LAZYDECK_UV=#{expected_uv}, got:\n#{out}",
    failures,
  )
  check(
    "wrapper populates runtime python bridge and version stamp",
    (var_dir/"lazydeck/python/cli.py").exist? &&
      (var_dir/"lazydeck/python/.lazydeck-version").read.strip == formula.version.to_s,
    "runtime python dir or version stamp missing under #{var_dir}",
    failures,
  )

  override_env = minimal_env.merge("LAZYDECK_UV" => "/custom/bin/uv")
  out2, err2, status2 = Open3.capture3(override_env, wrapper.to_s, "serve")
  check(
    "wrapper preserves explicit LAZYDECK_UV override",
    status2.success? && out2.include?("LAZYDECK_UV=/custom/bin/uv\n"),
    "exit=#{status2.exitstatus} out=#{out2.inspect} err=#{err2.inspect}",
    failures,
  )
end

Dir.mktmpdir("lazydeck-formula-race-test-") do |tmp|
  root = Pathname.new(tmp)
  stage = root/"stage"
  prefix = root/"prefix"
  var_dir = root/"var"
  (stage/"python/vendor/devkit_client").mkpath
  (stage/"python/cli.py").write("print('ok')\n")
  (stage/"python/pyproject.toml").write("[project]\nname='lazydeck'\n")
  (stage/"python/uv.lock").write("version = 1\n")
  40.times { |i| (stage/"python/vendor/devkit_client/mod_#{i}.py").write("# padding\n" * 256) }
  (stage/"lazydeck").write(<<~SH)
    #!/bin/sh
    set -eu
    test -f "$LAZYDECK_PYTHON_DIR/cli.py"
    test -f "$LAZYDECK_PYTHON_DIR/pyproject.toml"
    test -f "$LAZYDECK_PYTHON_DIR/uv.lock"
    test -f "$LAZYDECK_PYTHON_DIR/vendor/devkit_client/mod_39.py"
    test "$(cat "$LAZYDECK_PYTHON_DIR/.lazydeck-version")" = "#{formula.version}"
  SH
  FileUtils.chmod(0o755, stage/"lazydeck")

  formula.define_singleton_method(:prefix) { prefix }
  formula.define_singleton_method(:var) { var_dir }

  prefix.mkpath
  Pathname.activate_extensions!
  Dir.chdir(stage) { formula.install }
  wrapper = prefix/"bin/lazydeck"
  FileUtils.chmod(0o755, wrapper)

  race_errors = []
  5.times do |round|
    # Simulate an upgrade from an older version where $runtime exists with a stale stamp.
    runtime_dir = var_dir/"lazydeck/python"
    FileUtils.rm_rf(var_dir/"lazydeck")
    runtime_dir.mkpath
    (runtime_dir/".lazydeck-version").write("0.0.1\n")

    threads = 8.times.map do
      Thread.new do
        _out, err, status = Open3.capture3(wrapper.to_s, "serve")
        status.success? ? nil : "round #{round}: exit=#{status.exitstatus} stderr=#{err.inspect}"
      end
    end
    race_errors.concat(threads.map(&:value).compact)
  end

  leftovers = Dir.glob((var_dir/"lazydeck/{.python-refresh.lock,.python-refresh.reclaim,python.tmp.*,python.old.*}").to_s)
  check(
    "concurrent wrapper invocations safely refresh runtime python bridge",
    race_errors.empty? && leftovers.empty?,
    "errors=#{race_errors.first(3).inspect} (total #{race_errors.size}), leftovers=#{leftovers.inspect}",
    failures,
  )

  # Stale lock left by a crashed process should be reclaimed rather than wedging startup.
  FileUtils.rm_rf(var_dir/"lazydeck")
  stale_lock = var_dir/"lazydeck/.python-refresh.lock"
  stale_lock.mkpath
  (stale_lock/"pid").write("999999\n")
  _out3, err3, status3 = Open3.capture3(wrapper.to_s, "serve")
  check(
    "wrapper reclaims stale refresh lock from a dead PID",
    status3.success? && !stale_lock.exist? && (var_dir/"lazydeck/python/cli.py").exist?,
    "exit=#{status3.exitstatus} stderr=#{err3.inspect} lock_exists=#{stale_lock.exist?}",
    failures,
  )

  # Concurrent invocations racing to reclaim the same dead-PID lock must serialize
  # rather than deleting the winner's new lock and nesting python.tmp.* inside $runtime.
  stale_race_errors = []
  stale_nested = []
  10.times do |round|
    FileUtils.rm_rf(var_dir/"lazydeck")
    stale_lock.mkpath
    (stale_lock/"pid").write("999999\n")

    threads = 8.times.map do
      Thread.new do
        _out, err, status = Open3.capture3(wrapper.to_s, "serve")
        status.success? ? nil : "round #{round}: exit=#{status.exitstatus} stderr=#{err.inspect}"
      end
    end
    stale_race_errors.concat(threads.map(&:value).compact)
    stale_nested.concat(Dir.glob((var_dir/"lazydeck/python/python.tmp.*").to_s))
  end
  stale_leftovers = Dir.glob((var_dir/"lazydeck/{.python-refresh.lock,.python-refresh.reclaim,python.tmp.*,python.old.*}").to_s)
  check(
    "concurrent stale-lock reclamation serializes without corrupting runtime dir",
    stale_race_errors.empty? && stale_nested.empty? && stale_leftovers.empty?,
    "errors=#{stale_race_errors.first(3).inspect}, nested=#{stale_nested.first(3).inspect}, leftovers=#{stale_leftovers.inspect}",
    failures,
  )

  # A lock held by a live process owned by another user (e.g. PID 1, where
  # kill -0 fails with EPERM) must not be mistaken for a dead PID and stolen.
  if Process.uid != 0
    FileUtils.rm_rf(var_dir/"lazydeck")
    stale_lock.mkpath
    (stale_lock/"pid").write("1\n")
    minimal_env = { "PATH" => "/usr/bin:/bin:/usr/sbin:/sbin" }
    still_waiting = false
    lock_preserved = false
    completed = false
    Open3.popen3(minimal_env, wrapper.to_s, "serve") do |stdin, stdout, stderr, wait_thr|
      stdin.close
      sleep 0.35
      still_waiting = wait_thr.alive?
      lock_preserved = (stale_lock/"pid").exist? && (stale_lock/"pid").read.strip == "1"
      FileUtils.rm_rf(stale_lock)
      finished = wait_thr.join(5)
      if finished
        completed = wait_thr.value.success?
      else
        Process.kill("TERM", wait_thr.pid) rescue nil
        wait_thr.join(2)
      end
      stdout.read
      stderr.read
    end
    check(
      "wrapper waits instead of stealing a live cross-user lock (EPERM on kill -0)",
      still_waiting && lock_preserved && completed && (var_dir/"lazydeck/python/cli.py").exist?,
      "still_waiting=#{still_waiting} lock_preserved=#{lock_preserved} completed=#{completed}",
      failures,
    )
  end

  # A corrupt PID of 0 must be reclaimed rather than wedging forever because
  # kill -0 0 signals the caller's own process group and always succeeds.
  FileUtils.rm_rf(var_dir/"lazydeck")
  stale_lock.mkpath
  (stale_lock/"pid").write("0\n")
  zero_ok = false
  zero_timed_out = false
  zero_err = ""
  Open3.popen3(wrapper.to_s, "serve") do |stdin, stdout, stderr, wait_thr|
    stdin.close
    if wait_thr.join(5)
      zero_ok = wait_thr.value.success?
    else
      zero_timed_out = true
      Process.kill("TERM", wait_thr.pid) rescue nil
      wait_thr.join(2)
    end
    stdout.read
    zero_err = stderr.read
  end
  check(
    "wrapper reclaims corrupt zero-PID lock instead of hanging on kill -0 0",
    !zero_timed_out && zero_ok && !stale_lock.exist? && (var_dir/"lazydeck/python/cli.py").exist?,
    "timed_out=#{zero_timed_out} ok=#{zero_ok} lock_exists=#{stale_lock.exist?} stderr=#{zero_err.inspect}",
    failures,
  )
end

exit(failures.empty? ? 0 : 1)
