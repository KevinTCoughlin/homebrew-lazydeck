class Lazydeck < Formula
  desc "Terminal UI for managing a fleet of Steam devkits"
  homepage "https://github.com/KevinTCoughlin/lazydeck"
  license "MIT"

  depends_on "uv"

  on_macos do
    if Hardware::CPU.arm?
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.6/lazydeck_0.6.6_darwin_arm64.tar.gz"
      sha256 "df5f409d3bbeaf6da561c0b5efa7b0ab65ab6996ac9f7608272ca6a76c393536"
    else
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.6/lazydeck_0.6.6_darwin_amd64.tar.gz"
      sha256 "78182ec8e1474db93321d4600bf1657f3d81d017c12d13c24869333273103c79"
    end
  end

  on_linux do
    if Hardware::CPU.arm?
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.6/lazydeck_0.6.6_linux_arm64.tar.gz"
      sha256 "a1f21848dee512c2b5d7c07f70d18c1522b26f89e94f69f44073c718c0fc1966"
    else
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.6/lazydeck_0.6.6_linux_amd64.tar.gz"
      sha256 "a6ed1621ab7d7138547d15b7a97a5c86f49ef981b60900f865fab28ce7c9fe23"
    end
  end

  def install
    libexec.install "python"
    libexec.install "lazydeck" => "lazydeck-bin"

    # Upstream releases starting after v0.1.0 bundle a man page and shell
    # completions in the archive; guard on presence so this formula keeps
    # working for both older and newer release layouts.
    man1.install "docs/lazydeck.1" if File.exist?("docs/lazydeck.1")
    bash_completion.install "completions/lazydeck.bash" => "lazydeck" if File.exist?("completions/lazydeck.bash")
    zsh_completion.install "completions/_lazydeck" if File.exist?("completions/_lazydeck")
    fish_completion.install "completions/lazydeck.fish" if File.exist?("completions/lazydeck.fish")

    (bin/"lazydeck").write <<~EOS
      #!/bin/sh
      set -eu
      runtime_parent="#{var}/lazydeck"
      runtime="$runtime_parent/python"
      # Refresh the bridge on every version change: an upgrade must not keep
      # running the previous release's cli.py against the new binary.
      # Serialize and stage refreshes so concurrent invocations never wipe
      # $runtime out from under one another.
      if [ "$(cat "$runtime/.lazydeck-version" 2>/dev/null)" != "#{version}" ]; then
        mkdir -p "$runtime_parent"
        lock="$runtime_parent/.python-refresh.lock"
        attempts=0
        while ! mkdir "$lock" 2>/dev/null; do
          if [ -f "$lock/pid" ]; then
            lock_pid="$(cat "$lock/pid" 2>/dev/null || true)"
            case "$lock_pid" in
              ""|*[!0-9]*) ;;
              *)
                if ! kill -0 "$lock_pid" 2>/dev/null; then
                  rm -rf "$lock"
                  continue
                fi
                ;;
            esac
          fi
          attempts=$((attempts + 1))
          if [ "$attempts" -ge 200 ]; then
            rm -rf "$lock"
            attempts=0
            continue
          fi
          sleep 0.05 2>/dev/null || sleep 1
        done
        printf '%s\n' "$$" > "$lock/pid"
        staging=""
        old=""
        cleanup() {
          if [ -n "$staging" ]; then
            rm -rf "$staging"
          fi
          if [ -n "$old" ]; then
            if [ ! -e "$runtime" ] && [ -e "$old" ]; then
              mv "$old" "$runtime" 2>/dev/null || true
            fi
            rm -rf "$old"
          fi
          rm -rf "$lock"
        }
        trap cleanup EXIT
        trap 'cleanup; trap - INT; kill -INT $$' INT
        trap 'cleanup; trap - TERM; kill -TERM $$' TERM

        if [ "$(cat "$runtime/.lazydeck-version" 2>/dev/null)" != "#{version}" ]; then
          staging="$runtime_parent/python.tmp.$$"
          rm -rf "$staging"
          mkdir -p "$staging"
          cp -R "#{libexec}/python/." "$staging/"
          printf '%s\n' "#{version}" > "$staging/.lazydeck-version"
          old="$runtime_parent/python.old.$$"
          rm -rf "$old"
          if [ -e "$runtime" ]; then
            mv "$runtime" "$old"
          fi
          mv "$staging" "$runtime"
          staging=""
          rm -rf "$old"
          old=""
        fi

        cleanup
        trap - EXIT INT TERM
      fi
      export LAZYDECK_PYTHON_DIR="$runtime"
      export UV_PROJECT_ENVIRONMENT="#{var}/lazydeck/venv"
      export LAZYDECK_UV="${LAZYDECK_UV:-#{Formula["uv"].opt_bin}/uv}"
      exec "#{libexec}/lazydeck-bin" "$@"
    EOS
  end

  # Mirrors upstream's packaging/systemd/user/lazydeck-serve.service: the
  # local HTTP API used by Godot/Unity editor integrations. Not started
  # automatically; opt in with `brew services start lazydeck`.
  service do
    run [opt_bin/"lazydeck", "serve"]
    keep_alive crashed: true
    environment_variables PATH: std_service_path_env
    log_path var/"log/lazydeck.log"
    error_log_path var/"log/lazydeck.error.log"
  end

  test do
    assert_path_exists libexec/"lazydeck-bin"
    assert_path_exists libexec/"python/cli.py"
  end
end
