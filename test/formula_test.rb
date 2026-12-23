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

exit(failures.empty? ? 0 : 1)
