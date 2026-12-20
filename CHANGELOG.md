# Changelog

All notable changes to termHUD are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/); the current version is in [VERSION](VERSION).

## [Unreleased]

## [0.1.1] - 2026-12-20

### Changed
- Rebuilt against HUDKit 0.6.1.

## [0.1.0] - 2026-12-16

### Added
- Persistent hover-panel terminal powered by SwiftTerm (`LocalProcessTerminalView`) running a login shell that stays alive across hide and show.
- Contract 0.6 manifest commands and shortcut handoff (`toggle` with default `⌃⌥T`, `run` with inline command input and `agents: false`, `new-session` with confirmation, and `open-in` to open the current working directory in your terminal app).
- Focus and keyboard safety: never steals focus on dock hover (`reason=hover`), focuses the terminal on summon/click and returns focus to the previous app on hide (toggle hotkey or pressing Escape twice quickly), enables macOS Secure Keyboard Entry only while a password prompt disables pty echo and the panel is key, and respects IME composition.
- Safe `run` command handling: rejects multi-line text and only appends Return when the shell itself is the foreground process group.
- Settings (`shell`, `fontName`, `fontSize`, `opacity`, `dropEdge`, `keepSessionOnHide`) with `settings.json` schema and `termhud` CLI shorthands.
- Deterministic `--snapshot` rendering (normal and `--snapshot-mode secure`) with full environment isolation.

