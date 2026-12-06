# Extensive Onboarding Guide

This guide walks you step-by-step from a fresh Mac setup to capturing any macOS window with **Double Shift (`Left⇧+Right⇧`)** (or **`⌃⌥A`**) and inspecting it inside **Google Antigravity**.

Estimated time: **3–5 minutes**.

---

## Part 1: Prerequisites & Quick Environment Check

Antigravity Appshot is designed to require **no third-party package managers** (no Homebrew, Node.js, or pip). You only need:

1. **macOS 13 (Ventura) or newer** (Apple Silicon or Intel).
2. **Apple Command Line Tools** (provides `swiftc`, `codesign`, and `/usr/bin/python3`).
3. **Google Antigravity** desktop app installed at `/Applications/Antigravity.app` (or `~/Applications/Antigravity.app`).

Verify your prerequisites in Terminal:

```sh
sw_vers
xcrun --find swiftc
/usr/bin/python3 --version
```

- If `xcrun --find swiftc` fails, run `xcode-select --install`, follow the Apple installer dialog, and wait until it completes before continuing.
- Any `/usr/bin/python3` version **3.9 or later** works (macOS ships Python 3.9+ with Apple Command Line Tools).

---

## Part 2: Clone and Run the Installer

```sh
git clone https://github.com/anopows/antigravity-appshot.git
cd antigravity-appshot
./install.sh
```

### What `./install.sh` Does (No `sudo` Required)

1. **Compiles `Antigravity Appshot.app`** natively for your Mac's architecture (`arm64` or `x86_64`) and applies a local ad-hoc signature (`codesign --sign -`).
2. **Verifies the bundle** using `--check-bundle`.
3. **Installs the app** atomically to `~/Applications/Antigravity Appshot.app` (rolls back automatically if any step fails).
4. **Registers a per-user LaunchAgent** at `~/Library/LaunchAgents/io.github.anopows.antigravity-appshot.plist` so the helper starts automatically when you log into macOS.
5. **Installs the Antigravity plugin** to `~/.gemini/config/plugins/antigravity-appshot/`, writes `mcp_config.json` pointing at `/usr/bin/python3`, and runs a live JSON-RPC smoke test against `appshot_mcp.py`.
6. **Installs the CLI wrapper** at `~/.local/bin/agy-appshot`.
7. **Creates `~/.gemini/appshots/`** with `0700` (owner-only) permissions.

### Useful Installer Flags

| Flag | When to use it |
| --- | --- |
| `--no-plugin` | Install only the macOS capture app & CLI (skip `~/.gemini/config/plugins/antigravity-appshot`). |
| `--no-cli` | Skip creating `~/.local/bin/agy-appshot`. |
| `--no-launch-agent` | Install the app without registering/starting the login LaunchAgent. |
| `--replace-existing` | Replace a previously installed `~/Applications/Antigravity Appshot.app` that had a different bundle ID (for example, migrating from an older local prototype). |

After installation finishes, look at the **top-right macOS menu bar**: you should see a small **camera viewfinder icon**.

---

## Part 3: Grant macOS Permissions (One-Time Setup)

macOS protects screen contents and cross-app UI inspection behind two privacy permissions. Appshot works best when both are enabled for **`Antigravity Appshot`**.

### Step 3.1: Open the Built-In Permissions Helper

1. Click the **camera viewfinder icon** in the macOS menu bar.
2. Select **Settings → Permissions Status & Setup…**.
3. The dialog displays the live status of both permissions and includes direct buttons to open the exact System Settings panes.

### Step 3.2: Enable Screen Recording

**Why it is needed:** Allows `screencapture` to capture actual window contents (instead of blank wallpaper or empty frames).

1. Click **Open Screen Recording Settings** in the dialog (or open **System Settings → Privacy & Security → Screen & System Audio Recording**).
2. Turn **ON** the switch next to **Antigravity Appshot**.
3. If **Antigravity Appshot** is not yet in the list:
   - Click the **`+`** button at the bottom of the list.
   - Press **`⌘⇧G`** (Command + Shift + G) in the file picker.
   - Type `~/Applications/Antigravity Appshot.app` and press **Return**, then click **Open**.
4. macOS may prompt **Quit & Reopen** — click **Quit & Reopen** (or restart it via Terminal below).

### Step 3.3: Enable Accessibility

**Why it is needed:**
- Reads the focused window's Accessibility tree (`ax_text`) so Antigravity receives clean, exact text (code, error messages, headings, selected text) in addition to the PNG.
- Reads browser URLs from address bars when available.
- Sends **`⌘L`** (focus composer) and **`⌘V`** (paste screenshot) after activating Antigravity.

1. Click **Open Accessibility Settings** in the dialog (or open **System Settings → Privacy & Security → Accessibility** — on some macOS versions this pane is labeled **Device Control and Data Access**).
2. Turn **ON** the switch next to **Antigravity Appshot**.
3. If it is missing from the list, click **`+`**, press **`⌘⇧G`**, enter `~/Applications/Antigravity Appshot.app`, and click **Open**.

### Step 3.4: Restart the Helper After Granting Permissions

Restart the LaunchAgent so macOS picks up the newly granted TCC permissions immediately:

```sh
launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
```

### Step 3.5: Run the Self-Check (`--doctor`)

Click the menu bar icon → **Settings → Run Self-Check…**, or run:

```sh
~/Applications/Antigravity\ Appshot.app/Contents/MacOS/AntigravityAppshot --doctor
```

Expected output when everything is ready:

```text
Antigravity Appshot v0.2.0 — Self-Check
  macOS:             Version ...
  Bundle ID:         io.github.anopows.antigravity-appshot
  Hotkey:            ⇧+⇧
  Screen Recording:  [OK]
  Accessibility:     [OK]
  Antigravity.app:   [OK] /Applications/Antigravity.app
  AGY Plugin:        [OK] /Users/<you>/.gemini/config/plugins/antigravity-appshot
  LaunchAgent:       [OK]
  Storage Folder:    [OK] /Users/<you>/.gemini/appshots

All checks passed. Press ⇧+⇧ from any window to capture and beam it into Antigravity.
```

> **Note about running `--doctor` from Terminal:** macOS evaluates Accessibility and Screen Recording permissions against the *responsible process* (Terminal.app when run from a terminal). If `--doctor` in Terminal reports `[MISSING]` even though you enabled **Antigravity Appshot**, check the status via the menu bar **Settings → Run Self-Check…** dialog instead — that runs directly inside the `Antigravity Appshot.app` process.

### Step 3.6 (Optional): Browser URL Automation Prompt

The first time you press Double Shift (`⇧+⇧`) while viewing **Google Chrome, Safari, Arc, Brave, Microsoft Edge, Vivaldi, or Orion** (if Accessibility does not already provide the URL), macOS may show a one-time dialog:

> *"Antigravity Appshot" wants access to control "Google Chrome".*

Click **Allow** so Appshot can record the exact active tab URL even when a browser hides its address bar from the Accessibility tree. If you decline, captures still work — only the AppleScript URL fallback is skipped.

---

## Part 4: Verify the Plugin Inside Antigravity

Antigravity automatically discovers plugins installed in `~/.gemini/config/plugins/`.

1. **Open Antigravity** (or start a new turn/conversation if it was already open — plugins discovered in `~/.gemini/config/plugins/` load automatically; if MCP servers don't appear immediately, restart Antigravity once).
2. **Verify the plugin is enabled:**
   - Open **Customizations / Plugins** in Antigravity and confirm **Antigravity Appshot** (`antigravity-appshot`) is listed and enabled.
   - Open **Additional Options (`...`) → MCP Servers** and confirm **`antigravity-appshot`** is connected with 4 tools: `appshot_latest`, `appshot_list`, `appshot_get`, and `appshot_diff`.
3. **Take your first live Appshot:**
   - Switch to any browser tab, terminal, or desktop app.
   - Press **Double Shift (`Left⇧+Right⇧`)** simultaneously (or **`⌃⌥A`** if selected in the menu bar).
   - Watch what happens:
     1. A subtle shutter border flashes around the captured window (toggleable in the menu bar).
     2. Antigravity comes to the foreground.
     3. Your composer focuses (`⌘L`) and the shadow-free PNG screenshot pastes automatically (`⌘V`).
4. **Test the MCP context:**
   - In the Antigravity composer (either with the pasted screenshot or in a fresh message), ask:
     > *"Look at my latest appshot — what app, window title, and URL did I just capture?"*
   - Antigravity activates the `appshot` skill, calls `appshot_latest`, reads the structured Accessibility text + URL + timestamp, and (when visual details matter) inspects `image_path` directly with `read_file`.

### Try These Workflows Next

- **Debug an error popup or terminal stack trace:** Press `⇧+⇧` on Terminal/Xcode/browser DevTools, then type *"Why is this failing?"*.
- **Compare before/after UI changes:** Capture state A with `⇧+⇧`, make a change, capture state B with `⇧+⇧`, then ask Antigravity *"Compare my last two appshots."* (Uses `appshot_diff`.)
- **Inspect a long webpage or dashboard:** Capture Chrome/Safari with `⇧+⇧` and ask *"Extract the metrics from this dashboard and check the URL."*

---

## Part 5: Customization & Power-User Integrations

### Change the Global Hotkey

Switch live from the menu bar (**Settings → Trigger Hotkey** submenu) between **Double Shift (`Left⇧+Right⇧`)**, **`⌃⌥A`**, **Double Command (`⌘+⌘`)**, **Double Option (`⌥+⌥`)**, and **`⌃⌥S`**, or configure any custom shortcut using `defaults`:

```sh
# Example: Control + Option + A
defaults write io.github.anopows.antigravity-appshot HotkeyKey "a"
defaults write io.github.anopows.antigravity-appshot HotkeyModifiers "control+option"

# Restart the helper to apply
launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
```

Supported values:
- `HotkeyPreset`: `double-shift` (default), `ctrl+opt+a`, `double-command`, `double-option`, `ctrl+opt+s`.
- `HotkeyKey`: any single letter `a`–`z` or digit `0`–`9` (overrides `HotkeyPreset` when set).
- `HotkeyModifiers`: `+`-separated combination of `control` (`ctrl`), `option` (`alt`), `shift`, `command` (`cmd`).

To reset back to Double Shift (`⇧+⇧`):

```sh
defaults delete io.github.anopows.antigravity-appshot HotkeyPreset
defaults delete io.github.anopows.antigravity-appshot HotkeyKey
defaults delete io.github.anopows.antigravity-appshot HotkeyModifiers
launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
```

### Capture-Only Hotkey Mode (No Auto-Switch to Antigravity)

If you prefer the hotkey to save the capture and copy the PNG silently without switching focus to Antigravity:

```sh
defaults write io.github.anopows.antigravity-appshot AutoBeam -bool false
launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
```

You can still trigger **Capture & Beam** anytime from the menu bar or `agy-appshot --beam`.

### Adjust Capture History Retention

By default, Antigravity Appshot keeps the newest **30** timestamped capture folders in `~/.gemini/appshots/` and automatically prunes older ones. Change this (1–500):

```sh
defaults write io.github.anopows.antigravity-appshot MaxHistory -int 50
launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
```

### Custom Antigravity App Path or Bundle ID

If your Antigravity app is installed in a custom location or uses a beta/canary bundle ID:

```sh
defaults write io.github.anopows.antigravity-appshot AntigravityAppPath "/Applications/Antigravity.app"
defaults write io.github.anopows.antigravity-appshot AntigravityBundleID "com.google.antigravity"
```

### Add `agy-appshot` to Your `PATH`

If `agy-appshot` isn't found in your shell, add `~/.local/bin` to `~/.zshrc`:

```sh
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

### Trigger from Raycast, Alfred, BetterTouchTool, or macOS Shortcuts

Because `agy-appshot` is a standalone CLI, you can bind it to any launcher or workflow:

- **Capture & Beam:** `$HOME/.local/bin/agy-appshot --beam`
- **Capture & Copy only:** `$HOME/.local/bin/agy-appshot`
- **Capture JSON to stdout (for scripting):** `$HOME/.local/bin/agy-appshot --no-clipboard --json`

### Coexisting With Other Plugins

If you already have another Antigravity plugin that provides an `appshot_latest` tool (for example, a custom personal bridge plugin), you have two clean options:
1. Disable the older plugin's appshot tool or disable `antigravity-appshot` in Antigravity's Plugins UI, **or**
2. Run `./install.sh --no-plugin` to use the native macOS capture app with your existing plugin (the capture directory `~/.gemini/appshots/latest.{json,png}` uses the exact same schema!).

---

## Need Help?

See **[docs/TROUBLESHOOTING.md](TROUBLESHOOTING.md)** for solutions to every common macOS permission, hotkey, and Antigravity issue.
