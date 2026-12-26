class Lazydeck < Formula
  desc "Terminal UI for managing a fleet of Steam devkits"
  homepage "https://github.com/KevinTCoughlin/lazydeck"
  license "MIT"

  depends_on "uv"

  on_macos do
    if Hardware::CPU.arm?
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.7/lazydeck_0.6.7_darwin_arm64.tar.gz"
      sha256 "42472014077aadbe46a16cc8f816294975ba8a2e069478542d99eb9d3bf79715"
    else
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.7/lazydeck_0.6.7_darwin_amd64.tar.gz"
      sha256 "737c1bf0fbc167bb5650b7f0c881a2a2b2e912efb949fa19e1192e0bc261b517"
    end
  end

  on_linux do
    if Hardware::CPU.arm?
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.7/lazydeck_0.6.7_linux_arm64.tar.gz"
      sha256 "58307e66379746ce6c3bc9085cb1172e25460ff3a93e2c4ea94657ec0ced5b7a"
    else
      url "https://github.com/KevinTCoughlin/lazydeck/releases/download/v0.6.7/lazydeck_0.6.7_linux_amd64.tar.gz"
      sha256 "988a4662f650e145b5620f430055f5ee5b6d23397e28ca3bd6a453d8c214ac3c"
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
        reclaim="$runtime_parent/.python-refresh.reclaim"
        lock_owned=0
        reclaim_owned=0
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
          if [ "$lock_owned" -eq 1 ]; then
            lock_owned=0
            if [ ! -f "$lock/pid" ] || [ "$(cat "$lock/pid" 2>/dev/null || true)" = "$$" ]; then
              rm -rf "$lock"
            fi
          fi
          if [ "$reclaim_owned" -eq 1 ]; then
            reclaim_owned=0
            rm -rf "$reclaim"
          fi
        }
        trap cleanup EXIT
        trap 'cleanup; trap - INT; kill -INT $$' INT
        trap 'cleanup; trap - TERM; kill -TERM $$' TERM

        pid_alive() {
          case "$1" in
            ""|0*|*[!0-9]*) return 1 ;;
          esac
          kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1
        }

        attempts=0
        last_pid=""
        while ! mkdir "$lock" 2>/dev/null; do
          lock_pid="$(cat "$lock/pid" 2>/dev/null || true)"
          if [ "$lock_pid" != "$last_pid" ]; then
            last_pid="$lock_pid"
            attempts=0
          fi
          case "$lock_pid" in
            "")
              attempts=$((attempts + 1))
              if [ "$attempts" -ge 200 ]; then
                if mkdir "$reclaim" 2>/dev/null; then
                  reclaim_owned=1
                  cur_pid="$(cat "$lock/pid" 2>/dev/null || true)"
                  if [ -z "$cur_pid" ]; then
                    rm -rf "$lock"
                    if mkdir "$lock" 2>/dev/null; then
                      lock_owned=1
                      printf '%s\n' "$$" > "$lock/pid.tmp.$$"
                      mv "$lock/pid.tmp.$$" "$lock/pid"
                    fi
                  fi
                  reclaim_owned=0
                  rm -rf "$reclaim"
                  if [ "$lock_owned" -eq 1 ]; then
                    break
                  fi
                  attempts=0
                  continue
                elif [ "$attempts" -ge 220 ]; then
                  rm -rf "$reclaim"
                  attempts=0
                  continue
                fi
              fi
              ;;
            *)
              if ! pid_alive "$lock_pid"; then
                if mkdir "$reclaim" 2>/dev/null; then
                  reclaim_owned=1
                  cur_pid="$(cat "$lock/pid" 2>/dev/null || true)"
                  if [ "$cur_pid" = "$lock_pid" ] && ! pid_alive "$cur_pid"; then
                    rm -rf "$lock"
                    if mkdir "$lock" 2>/dev/null; then
                      lock_owned=1
                      printf '%s\n' "$$" > "$lock/pid.tmp.$$"
                      mv "$lock/pid.tmp.$$" "$lock/pid"
                    fi
                  fi
                  reclaim_owned=0
                  rm -rf "$reclaim"
                  if [ "$lock_owned" -eq 1 ]; then
                    break
                  fi
                  continue
                fi
                attempts=$((attempts + 1))
                if [ "$attempts" -ge 200 ]; then
                  rm -rf "$reclaim"
                  attempts=0
                  continue
                fi
              else
                attempts=0
              fi
              ;;
          esac
          sleep 0.05 2>/dev/null || sleep 1
        done
        if [ "$lock_owned" -eq 0 ]; then
          lock_owned=1
          printf '%s\n' "$$" > "$lock/pid.tmp.$$"
          mv "$lock/pid.tmp.$$" "$lock/pid"
        fi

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
