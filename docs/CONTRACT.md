# termHUD's MacHUD contract

termHUD implements HUDKit contract 0.6. MacHUD reads `termHUD.app/Contents/Resources/machud.json` without launching the app and drives the running app over its Unix socket. Shared rules (socket framing, required verbs, `subscribe`, settings schema format, shortcut handoff) are specified in HUDKit's [docs/CONTRACT.md](../../hudkit/docs/CONTRACT.md); this page lists what termHUD adds.

- Manifest: `Sources/termHUD/Resources/machud.json` (`xyz.machud.termhud`, socket `termhud`, panel `main`: `kind: hover`, `order: 90`, symbol `terminal`, default `680x380`, settings schema `settings.json`).
- Hover and focus:
  - `panel show ... reason=hover` orders the panel in without taking keyboard focus or activating the app.
  - Every other show (`reason=summon`, `reason=click`, plain `panel show`, hotkey toggle, `action run`) makes the panel key and focuses the terminal view.
  - Hiding releases macOS Secure Keyboard Entry immediately and returns focus to the previous app when the panel held focus.
  - When MacHUD assigns a frame (`panel frame`) or dock edge (`from=`/`to=`), those win. Otherwise, termHUD slides in from `dropEdge`.
- Secure Keyboard Entry: enabled (`EnableSecureEventInput`) only while the panel is key and the pty is in canonical mode with echo disabled (`ICANON && !ECHO`, e.g. `sudo`); released immediately on resign key, hide, shell exit, or quit.
- Socket: `~/Library/Application Support/MacHUD/sockets/termhud.sock` (`0600`).
- CLI: `termhud <command> [key=value ...]` (`Contents/Helpers/termhud`). Shorthands: `run`, `new-session`, `open-in`, `settings get|set|schema`.

## Verbs

| Command | Args | Result |
|---|---|---|
| `hello` | | `{app, name, hudkit, version, panels, verbs, statusItem, hotkeys}` |
| `state` | | `{panels: [{id: "main", visible, mode, status}], hotkeys}`: `status` is the terminal title or abbreviated working directory |
| `subscribe` | `events=state,hotkeys` (optional) | acknowledged, then `state` and `hotkeys` events |
| `panel show` / `hide` / `toggle` | `id=main`, optional `from=`/`to=`/`anchor=`/`reason=` | `{visible, mode, onActiveSpace?}` |
| `panel frame` | `id=main x= y= w= h=` | AppKit screen coordinates; minimum `100x60` |
| `settings get` | `key=` (optional) | `{settings: {shell, fontName, fontSize, opacity, dropEdge, keepSessionOnHide, menuBar.consumed}}` |
| `settings set` | `key=value ...` | all-or-nothing validation before applying |
| `settings schema` | | `{schema}` from `settings.json` |
| `action run` | `text=<single-line command>` | refuses empty or multi-line text; shows panel; if shell is the pty foreground process group, clears any half-typed prompt (`⌃E ⌃U`) and sends `text` + Return (`executed: true`); otherwise types `text` without Return (`executed: false`). `{executed, shellForeground, visible}` |
| `action new-session` | | ends the running shell and starts a fresh login shell, showing the panel. `{running, visible}` |
| `action open-in` | `app=` (optional name or bundle id) | opens the shell's current working directory in the preferred installed terminal app (Ghostty, iTerm2, WezTerm, Kitty, Alacritty, Warp, Terminal.app). `{directory, app}` |
| `action show` / `hide` / `toggle` | | same as the panel verbs |
| `menu` / `menu-invoke` | `id=` (optional `title=`) | status menu consolidation |
| `quit` | | replies, terminates shell, releases secure input, quits and removes socket |
| `help` | | lists registered socket commands |

## Commands

Declared in `machud.json` (`HUDCommandHotKeys` handles standalone fallback when MacHUD is not hosting shortcuts):

| Id | Title | Runs | Default shortcut | Flags |
|---|---|---|---|---|
| `toggle` | Show termHUD | panel `main` | `⌃⌥T` | |
| `run` | Run in termHUD | `action run`, input `text` | none | `agents: false` |
| `new-session` | New terminal session | `action new-session` | none | `confirm: true` |
| `open-in` | Open working directory in Terminal | `action open-in` | none | |

## Settings

| Key | Type | Default | Range / Options |
|---|---|---|---|
| `shell` | path | `""` | empty (user login shell) or absolute path |
| `fontName` | string | `""` | empty (system monospace) or font name |
| `fontSize` | number | `13` | `9`–`32` |
| `opacity` | number | `0.9` | `0.3`–`1.0` |
| `dropEdge` | enum | `top` | `top`, `bottom`, `left`, `right` |
| `keepSessionOnHide` | bool | `true` | `true` / `false` |
| `menuBar.consumed` | bool | `true` | served by HUDKit (`<home>/menubar.json`) |

## Environment

| Variable | Read by | Effect |
|---|---|---|
| `TERMHUD_HOME` | app | base directory for `preferences.json` and `menubar.json` |
| `TERMHUD_SOCKET` | app, CLI | socket name instead of `termhud` |
| `TERMHUD_NO_HOTKEYS` | app | disable standalone global hotkey registration |
| `HUD_NO_ANNOUNCE` | HUDKit, build | skip MacHUD launch/build announcements |

## Launch flags

| Flag | Effect |
|---|---|
| `--snapshot <path.png>` | renders deterministic sample terminal output to a PNG and quits; serves no socket, spawns no shell, registers no hotkey, and announces nothing |
| `--snapshot-mode secure` | optional modifier with `--snapshot`: renders the Secure Keyboard Entry password-prompt header state |
