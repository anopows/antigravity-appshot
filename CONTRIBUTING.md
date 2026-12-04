# Contributing to Antigravity Appshot

Contributions, bug reports, and documentation improvements are welcome!

## Project Layout

- `Sources/AppshotCore.swift` — Pure, testable Swift logic (models, CLI parsing, hotkey parsing, URL heuristics, AX text clipping/deduplication, atomic storage, history pruning).
- `Sources/WindowCapture.swift` — macOS AppKit / CoreGraphics / Accessibility / AppleScript window capture, beaming into Antigravity, and `--doctor` diagnostics.
- `Sources/AppDelegate.swift` — Native macOS menu bar UI (`NSStatusItem`), Carbon global hotkey (`⌃⌥S`), and permissions/self-check dialogs.
- `Sources/main.swift` — Entry point supporting both the menu-bar app and CLI subcommands.
- `Tests/` — Native Swift unit tests (`main.swift`) and Python MCP / isolated end-to-end installer tests (`test_*.py`).
- `plugin/` — Standalone Antigravity plugin (`plugin.json`, `skills/appshot/SKILL.md`, `scripts/appshot_mcp.py`, `assets/logo.svg`).
- `build.sh`, `install.sh`, `uninstall.sh` — Build, per-user installation, and clean removal scripts.

## Design Principles

1. **Zero external dependencies:** Keep the macOS app pure Swift/AppKit/Foundation and the MCP server pure Python 3.9+ standard library so any Mac user with Apple Command Line Tools can install it cleanly.
2. **Privacy by default:** Captures stay local in `0700` directories; never add telemetry or network calls.
3. **Safe installation:** Never require `sudo`, never modify unrelated user files, and keep `install.sh` / `uninstall.sh` testable in an isolated temporary `HOME`.

## Running the Test Suite Locally

```sh
# Shell syntax check
for s in build.sh install.sh uninstall.sh; do bash -n "$s"; done

# Swift unit tests
xcrun swiftc Sources/AppshotCore.swift Tests/main.swift -o /tmp/appshot-swift-tests
/tmp/appshot-swift-tests

# Python MCP server & isolated end-to-end installer tests
/usr/bin/python3 -B -m unittest discover -s Tests -v
```

Please make sure all tests pass before opening a pull request.
