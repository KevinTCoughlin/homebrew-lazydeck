class Lazydeck < Formula
  desc "Terminal UI for managing a fleet of Steam devkits"
  homepage "https://github.com/KevinTCoughlin/lazydeck"
  license "MIT"

  depends_on "uv"

  on_macos do
    if Hardware::CPU.arm?
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.5/lazydeck_0.6.5_darwin_arm64.tar.gz"
      sha256 "dfeb09ed6c1a5f7c6cfa37038a4d099d9b7af409b446c509f6aed27b4a5e456e"
    else
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.5/lazydeck_0.6.5_darwin_amd64.tar.gz"
      sha256 "79717f7b197b98fe8d48aeb654f3483d89e29df23a49b7ed1bd30d669074fb9a"
    end
  end

  on_linux do
    if Hardware::CPU.arm?
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.5/lazydeck_0.6.5_linux_arm64.tar.gz"
      sha256 "9f8485cc34e3a7251f348ef9329ebd8b1224055384972cc9d38d632caa28d5bd"
    else
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.5/lazydeck_0.6.5_linux_amd64.tar.gz"
      sha256 "5537d8b1e2b54908bc5c96925566ca1bf2bb86901165b591b6efa21e1ea4ecf0"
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
