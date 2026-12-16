# termHUD

A MacHUD hover-panel terminal: one persistent login shell on HUD glass powered by SwiftTerm. macOS 14+.

## What it is

termHUD is a menu bar app (no Dock icon) with a single hover terminal panel (`main`) backed by SwiftTerm's `LocalProcessTerminalView`. A hotkey drops it in from the screen edge, gives the terminal keyboard focus, and keeps your shell session (`cd`, history, running commands) alive across hide and show. Press the hotkey again—or press Escape twice quickly—to hide the panel and return focus to the app you were in.

## Install

Check out HUDKit (the shared kit and build scripts) next to this repo, then install:

```sh
ls ~/dev            # hudkit  termhud
~/dev/termhud/install.sh
```

`install.sh` builds a release, quits a running copy, installs `/Applications/termHUD.app`, links the `termhud` CLI onto your PATH, and launches it.

## Use

| Key | Does |
|---|---|
| Control-Option-T | show or hide termHUD (proposed default) |
| Escape, Escape | hide termHUD and return focus to the previous app (suppressed during IME composition) |

While MacHUD runs it owns the shortcut (change it on MacHUD's Shortcuts page); standalone, termHUD registers the default itself. MacHUD's search bar offers:

- **Show termHUD** (`toggle`)
- **Run in termHUD** (`run`, inline command input; disabled for AI agents via `agents: false`)
- **New terminal session** (`new-session`, asks confirmation before restarting the shell)
- **Open working directory in Terminal** (`open-in`, hands the current directory off to your full terminal app)

Hovering termHUD's button in the MacHUD tool dock previews the panel without stealing keyboard focus. Clicking, summoning via hotkey, or running a command focuses the terminal.

During password prompts (when the pty is in canonical mode with echo disabled, such as `sudo`), termHUD enables macOS Secure Keyboard Entry only while the panel is key and releases it immediately on hide, resign key, or exit.

The menu bar icon offers Show/Hide, New Terminal Session, Open Directory in Terminal, and Quit; while MacHUD hosts menus, the icon hides automatically (opt out with `menuBar.consumed=false`).

## MacHUD contract

Panel `main`, kind `hover`, socket `termhud`. Verbs: the HUDKit set (`hello`, `state`, `subscribe`, `panel show|hide|toggle|frame`, `settings get|set|schema`, `action`, `menu`, `menu-invoke`, `quit`) plus `action run`, `action new-session`, and `action open-in`. Full reference: [docs/CONTRACT.md](docs/CONTRACT.md).

```sh
termhud hello
termhud panel toggle id=main
termhud run text="git status -sb"
termhud new-session
termhud open-in
termhud settings set fontSize=14 opacity=0.85
termhud quit
```

## Settings

| Key | Type | Default | Meaning |
|---|---|---|---|
| `shell` | path | `""` | path to the shell executable (empty uses your login shell) |
| `fontName` | string | `""` | monospace font family or PostScript name (empty uses system monospace) |
| `fontSize` | number | `13` | terminal font size in points (`9`–`32`) |
| `opacity` | number | `0.9` | terminal background opacity over HUD glass (`0.3`–`1.0`) |
| `dropEdge` | enum | `top` | slide edge (`top`, `bottom`, `left`, `right`) when shown without a dock placement |
| `keepSessionOnHide` | bool | `true` | keep the login shell alive while hidden; `false` terminates on hide |
| `menuBar.consumed` | bool | `true` | hide the menu bar icon while MacHUD hosts the menu |

Set them in MacHUD's settings window or with `termhud settings set key=value`. Stored in `~/Library/Application Support/termHUD/preferences.json`.

## Build from source

Needs Swift 5.9+ and HUDKit checked out next to this repo (`../hudkit`).

```sh
HUD_NO_ANNOUNCE=1 swift test     # termHUDKitTests + termHUDTests
HUD_NO_ANNOUNCE=1 ./build.sh     # build/termHUD.app (release; ./build.sh debug for debug)
./install.sh                     # build, install to /Applications, link CLI, launch
build/termHUD.app/Contents/MacOS/termHUD --snapshot /tmp/termhud.png
```

## Isolation env vars for testing

| Variable | Effect |
|---|---|
| `TERMHUD_HOME` | base directory for everything termHUD writes (default `~/Library/Application Support/termHUD`) |
| `TERMHUD_SOCKET` | socket name (default `termhud`); the CLI honours it too |
| `TERMHUD_NO_HOTKEYS` | set to skip registering global hotkeys |
| `HUD_NO_ANNOUNCE` | set to `1` so a test build or launch is not announced to a running MacHUD |

```sh
TERMHUD_HOME=$(mktemp -d) TERMHUD_SOCKET=termhud-test TERMHUD_NO_HOTKEYS=1 HUD_NO_ANNOUNCE=1 build/termHUD.app/Contents/MacOS/termHUD &
TERMHUD_SOCKET=termhud-test build/termHUD.app/Contents/Helpers/termhud hello
```

## License

MIT, see [LICENSE](LICENSE). Uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT).
