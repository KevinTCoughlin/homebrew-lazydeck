# homebrew-lazydeck

Homebrew tap for [lazydeck](https://github.com/KevinTCoughlin/lazydeck), a terminal UI for managing a fleet of Steam Deck and Steam Machine devkits.

## Install

```sh
brew tap kevintcoughlin/lazydeck
brew install lazydeck
```

Or in one step:

```sh
brew install kevintcoughlin/lazydeck/lazydeck
```

The formula installs the `lazydeck` binary, its `uv`-managed Python bridge, the `lazydeck(1)` man page, and shell completions for bash, zsh, and fish.

## Background service

To run the local HTTP API (`lazydeck serve`) used by editor integrations:

```sh
brew services start lazydeck
```

Logs are written to `$(brew --prefix)/var/log/lazydeck.log` and `lazydeck.error.log`.

## Links

- Site: [lazydeck.dev](https://lazydeck.dev/)
- Source & issues: [KevinTCoughlin/lazydeck](https://github.com/KevinTCoughlin/lazydeck)
- License: MIT
