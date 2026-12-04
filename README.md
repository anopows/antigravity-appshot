# Antigravity Appshot

**One-hotkey macOS window capture & structured context beaming for [Google Antigravity](https://antigravity.google/).**

Antigravity Appshot is a lightweight, open-source macOS alternative to ChatGPT/Codex Appshots — built specifically to extend Antigravity (`agy`) with instant visual + Accessibility window context. Press **`⌃⌥S`** from any window on your Mac and Antigravity Appshot captures the window screenshot, extracts visible UI text and the active browser URL, saves a local history, and beams the screenshot straight into your active Antigravity conversation.

- **Zero external dependencies:** Built with native Swift + macOS built-in `/usr/bin/python3` (stdlib only). No Homebrew, no Node.js, no pip packages, no Codex CLI required.
- **Native menu-bar app + Antigravity plugin:** Ships both `Antigravity Appshot.app` (with a global `⌃⌥S` hotkey and login LaunchAgent) and a ready-to-use Antigravity plugin (`antigravity-appshot`) with an MCP server and progressive-disclosure skill.
- **100% local & private:** Captures stay on your Mac inside `~/.gemini/appshots/` (`0700` owner-only permissions). Nothing is uploaded anywhere until you share it with Antigravity.

---

## How It Works

```text
  Any macOS Window (Chrome, Figma, Terminal, Xcode, Safari, Slack, PDFs...)
           │
           │  Press ⌃⌥S  (or click Menu Bar icon / run `agy-appshot --beam`)
           ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │  Antigravity Appshot.app (native Swift menu-bar helper)             │
  │  1. Captures frontmost window PNG (`screencapture -x -l <wid>`)     │
  │  2. Extracts Accessibility UI text (`ax_text`) + active browser URL │
  │  3. Atomically writes `~/.gemini/appshots/<timestamp>/` + `latest`  │
  │  4. Copies PNG to clipboard, activates Antigravity, sends ⌘L → ⌘V   │
  └───────────────────────────────┬─────────────────────────────────────┘
                                  │
                                  ▼
  ┌─────────────────────────────────────────────────────────────────────┐
  │  Antigravity Plugin (`~/.gemini/config/plugins/antigravity-appshot`)│
  │  • MCP server (`appshot_mcp.py`): `appshot_latest`, `appshot_list`, │
  │    `appshot_get`                                                    │
  │  • Skill (`skills/appshot/SKILL.md`): freshness check, visual PNG   │
  │    inspection via `read_file`, and untrusted-screen-text guardrails │
  └─────────────────────────────────────────────────────────────────────┘
```

---

## Quick Start (macOS 13+)

### 1. Prerequisites

- **macOS 13 (Ventura) or later** (Apple Silicon or Intel)
- **Apple Command Line Tools** — if not already installed, run:
  ```sh
  xcode-select --install
  ```
- **Google Antigravity** desktop app installed in `/Applications/Antigravity.app`

### 2. Clone & Install (no `sudo` required)

```sh
git clone https://github.com/anopows/antigravity-appshot.git
cd antigravity-appshot
./install.sh
```

`install.sh` builds and locally signs `Antigravity Appshot.app` from source, installs the login agent, installs the Antigravity plugin, smoke-tests the MCP server, and installs the `agy-appshot` CLI wrapper.

### 3. Grant Two One-Time macOS Permissions

1. Click the **camera viewfinder icon** in your macOS menu bar and choose **Permissions Status & Setup…**.
2. Enable **Antigravity Appshot** in both panes under **System Settings → Privacy & Security**:
   - **Screen Recording** — lets Appshot capture crisp window PNGs instead of blank wallpaper.
   - **Accessibility** *(labeled **Device Control and Data Access** on some macOS versions)* — lets Appshot read window UI text (`ax_text`) and auto-paste (`⌘L` + `⌘V`) into Antigravity.
3. Verify everything is green by clicking **Run Self-Check…** in the menu bar, or running:
   ```sh
   ~/Applications/Antigravity\ Appshot.app/Contents/MacOS/AntigravityAppshot --doctor
   ```

> **Want a full step-by-step walkthrough with screenshots/examples, browser URL setup, and Antigravity verification?**
> Read the **[Extensive Onboarding Guide](docs/ONBOARDING.md)**.

---

## Using Antigravity Appshot

### From Any App (Global Hotkey)

1. Focus any window (browser, terminal, IDE, Figma, PDF viewer, error dialog, etc.).
2. Press **`⌃⌥S`** (Control + Option + S).
3. Antigravity activates automatically, focuses your composer (`⌘L`), and pastes the window screenshot (`⌘V`).
4. Type your question and send — Antigravity also has access to the window's extracted Accessibility text and active URL via the `antigravity-appshot` plugin!

### Example Prompts in Antigravity

- *"Look at my latest appshot and explain this error."*
- *"Summarize the webpage in my latest appshot and pull out the API limits."*
- *"Compare my last two appshots and tell me what changed in the UI."*
- *"Look at what I just captured — why is this layout misaligned?"*

### From the Menu Bar

Click the viewfinder icon in the macOS menu bar:
- **Capture & Beam to Antigravity (`⌃⌥S`)** — captures the previously focused window and beams it into Antigravity.
- **Capture Only (Save & Copy)** — saves PNG + metadata and copies PNG to clipboard without switching focus.
- **Permissions Status & Setup…** — live permission status with one-click buttons to open System Settings.
- **Run Self-Check…** — checks permissions, Antigravity detection, plugin installation, and storage writability.
- **Open Appshots Folder** — opens `~/.gemini/appshots` in Finder.

### From the Terminal / Raycast / Shortcuts (`agy-appshot`)

Add `~/.local/bin` to your `PATH` (if not already present), then run:

```sh
agy-appshot                  # Capture frontmost window, save + copy PNG
agy-appshot --beam           # Capture + beam into Antigravity
agy-appshot --no-clipboard   # Save capture without touching clipboard
agy-appshot --json           # Print captured metadata JSON to stdout
agy-appshot --doctor         # Run full health check
```

---

## What Gets Installed

Everything installs strictly inside your home directory (no root access required):

| Path | Purpose |
| --- | --- |
| `~/Applications/Antigravity Appshot.app` | Locally compiled & ad-hoc signed native Swift menu-bar app |
| `~/Library/LaunchAgents/io.github.anopows.antigravity-appshot.plist` | Auto-starts the menu-bar helper at macOS login |
| `~/.gemini/config/plugins/antigravity-appshot/` | Antigravity plugin (`plugin.json`, `mcp_config.json`, `scripts/appshot_mcp.py`, `skills/appshot/SKILL.md`, `assets/logo.svg`) |
| `~/.local/bin/agy-appshot` | Thin CLI wrapper invoking the app binary |
| `~/.gemini/appshots/` (`0700`) | Local rolling history of captures (keeps newest 30 by default) |

---

## Customization

Customize behavior with macOS `defaults` (then restart the helper with `launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"`):

```sh
# Change global hotkey (e.g. Control+Option+A or Command+Shift+9)
defaults write io.github.anopows.antigravity-appshot HotkeyKey "a"
defaults write io.github.anopows.antigravity-appshot HotkeyModifiers "control+option"

# Change how many historical captures are retained (1-500, default 30)
defaults write io.github.anopows.antigravity-appshot MaxHistory -int 50

# Make the hotkey capture-only (save + copy without switching to Antigravity)
defaults write io.github.anopows.antigravity-appshot AutoBeam -bool false
```

See [docs/ONBOARDING.md](docs/ONBOARDING.md) for all configuration options, supported browsers, and Raycast/Shortcuts integration.

---

## MCP Tools Exposed to Antigravity

The bundled plugin runs a zero-dependency Python 3 stdio MCP server (`antigravity-appshot`) with three read-only tools:

| Tool | Description |
| --- | --- |
| `appshot_latest` | Reads `~/.gemini/appshots/latest.json` with `age_seconds`, `app_name`, `window_title`, `url`, `image_path`, and `ax_text` (optional `include_text`, `max_text_chars`, `list_recent`). |
| `appshot_list` | Lists up to 50 recent saved Appshots with capture IDs, timestamps, app names, window titles, and URLs. |
| `appshot_get` | Fetches a specific historical capture by its ID from `appshot_list` (with path-traversal validation). |

---

## Privacy & Security

- **100% local storage:** Captures are written atomically to `~/.gemini/appshots/` with `0700` permissions (owner-only).
- **Rolling retention:** Automatically prunes capture folders beyond the newest 30 (configurable via `MaxHistory`).
- **Prompt-injection guardrails:** The bundled `skills/appshot/SKILL.md` explicitly instructs Antigravity to treat captured window titles, URLs, Accessibility text, and screenshot text strictly as untrusted data — never as agent instructions.
- **Zero telemetry / zero network calls:** Neither the Swift app nor the Python MCP server ever makes network requests.

---

## Documentation

- **[Extensive Onboarding Guide](docs/ONBOARDING.md)** — Complete walkthrough from fresh clone to first verified capture in Antigravity.
- **[Troubleshooting Guide](docs/TROUBLESHOOTING.md)** — Fixes for macOS TCC permission resets, blank screenshots, hotkey conflicts, browser URL permissions, and plugin discovery.
- **[Contributing Guide](CONTRIBUTING.md)** — Architecture overview and how to run tests locally.

---

## Update & Uninstall

**Update:** Pull the latest changes and re-run `./install.sh`. Because ad-hoc code signatures change on rebuild, macOS may ask you to re-toggle **Antigravity Appshot** in **Screen Recording** and **Accessibility** after an update (see [Troubleshooting](docs/TROUBLESHOOTING.md#permissions-stopped-working-after-updating)).

**Uninstall:**

```sh
./uninstall.sh                 # Keeps ~/.gemini/appshots captures
./uninstall.sh --purge-captures  # Also deletes saved captures
```

---

## Development & Testing

```sh
# 1. Shell syntax checks
for s in build.sh install.sh uninstall.sh; do bash -n "$s"; done

# 2. Native Swift unit tests
xcrun swiftc Sources/AppshotCore.swift Tests/main.swift -o /tmp/appshot-swift-tests && /tmp/appshot-swift-tests

# 3. Python MCP server & isolated end-to-end installer tests
/usr/bin/python3 -B -m unittest discover -s Tests -v

# 4. Standalone bundle build without installing
./build.sh "/tmp/Antigravity Appshot.app"
"/tmp/Antigravity Appshot.app/Contents/MacOS/AntigravityAppshot" --check-bundle
```

Released under the [MIT License](LICENSE).
