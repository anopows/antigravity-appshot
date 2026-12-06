# Troubleshooting Guide

Most issues on macOS come down to TCC privacy permissions (Screen Recording / Accessibility) or LaunchAgent state. Check the matching symptom below.

---

## Quick Diagnostic First

Click the menu bar camera icon → **Settings → Run Self-Check…**, or run:

```sh
~/Applications/Antigravity\ Appshot.app/Contents/MacOS/AntigravityAppshot --doctor --json
```

And inspect LaunchAgent status:

```sh
launchctl print "gui/$(id -u)/io.github.anopows.antigravity-appshot"
```

---

## 1. Screenshots Show Only Desktop Wallpaper or Are Blank

**Cause:** macOS **Screen Recording** permission is missing or stale for `Antigravity Appshot`.

**Fix:**
1. Open **System Settings → Privacy & Security → Screen & System Audio Recording**.
2. Ensure **Antigravity Appshot** is toggled **ON**.
3. Restart the helper so macOS applies the permission:
   ```sh
   launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
   ```

---

## 2. Auto-Paste (`⌘V`) Does Not Happen, or `ax_text` Is Empty

**Cause:** macOS **Accessibility** permission is missing or stale. Without Accessibility permission, Appshot still captures the screenshot, copies it to the clipboard, and activates Antigravity — you can press `⌘V` manually, but auto-paste and Accessibility text extraction are disabled.

**Fix:**
1. Open **System Settings → Privacy & Security → Accessibility** *(called **Device Control and Data Access** on some macOS versions)*.
2. Toggle **Antigravity Appshot** **ON**.
3. Restart the helper:
   ```sh
   launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
   ```

---

## 3. Permissions Stopped Working After Updating

**Cause:** Because `./install.sh` compiles and locally ad-hoc signs (`codesign --sign -`) `Antigravity Appshot.app` on your Mac, rebuilding creates a new code signature hash. macOS TCC sometimes keeps the old signature in its database even though the toggle still looks ON.

**Fix:**
1. Open **System Settings → Privacy & Security → Accessibility** (and **Screen Recording**).
2. Select **Antigravity Appshot** and click the **`−`** (minus) button to remove the stale entry.
3. Click **`+`**, press **`⌘⇧G`**, enter `~/Applications/Antigravity Appshot.app`, and click **Open**.
4. Restart the helper:
   ```sh
   launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
   ```

---

## 4. Pressing Double Shift (`⇧+⇧`) or Your Hotkey Does Nothing

Check these three causes in order:

1. **Helper isn't running:** Look for the camera viewfinder icon in the macOS menu bar. If it's missing, start it:
   ```sh
   launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/io.github.anopows.antigravity-appshot.plist"
   ```
   Or double-click `~/Applications/Antigravity Appshot.app` directly.
2. **Hotkey conflict or keyboard layout:** If using a key combo that another app (Raycast, Alfred, Rectangle, Karabiner, BetterTouchTool, or macOS Keyboard Shortcuts) already claims, switch live from the menu bar **Settings → Trigger Hotkey** submenu (e.g. to **Double Shift `Left⇧+Right⇧`**, **`⌃⌥A`**, or **Double Command `⌘+⌘`**), or set a custom shortcut:
   ```sh
   defaults write io.github.anopows.antigravity-appshot HotkeyKey "a"
   defaults write io.github.anopows.antigravity-appshot HotkeyModifiers "control+option"
   launchctl kickstart -k "gui/$(id -u)/io.github.anopows.antigravity-appshot"
   ```
3. **Secure Input is active:** macOS disables global hotkeys while a password field or Secure Keyboard Entry (e.g., Terminal → *Secure Keyboard Entry*, 1Password prompt) has focus. Click outside the password field or trigger capture from the menu bar icon.

---

## 5. Antigravity Activates, but Screenshot Doesn't Paste Into the Composer

**Possible causes:**
- **Accessibility permission is off** (see #2 above).
- **Custom keybinding in Antigravity:** Appshot beams by sending `⌘L` (focus composer) followed by `⌘V` (paste). If you remapped `⌘L`, press `⌘V` manually — the captured PNG is already on your clipboard!
- **Cold start delay:** If Antigravity was completely closed, Electron may take longer than 2 seconds to finish launching. Just press `⌘V` once the composer loads, or ask Antigravity *"Look at my latest appshot"* (the capture is already saved to `~/.gemini/appshots/latest.json`).

---

## 6. Active Browser URL Is Empty

**Cause:** Some browsers (especially Chromium-based ones in fullscreen or compact mode) don't always expose the full URL in the Accessibility tree, so Appshot falls back to AppleScript (`osascript`).

**Fix:**
1. Open **System Settings → Privacy & Security → Automation**.
2. Expand **Antigravity Appshot** and enable your browser (**Google Chrome**, **Safari**, **Arc**, **Brave Browser**, **Microsoft Edge**, **Vivaldi**, or **Orion**).
3. Supported browsers for AppleScript URL fallback: Chrome, Chrome Canary, Safari, Safari Technology Preview, Arc, Brave, Microsoft Edge, Vivaldi, Orion. Other browsers (like Firefox) rely on Accessibility URL extraction.

---

## 7. Antigravity Doesn't Show the `antigravity-appshot` Plugin or MCP Tools

**Fix:**
1. Verify the plugin files exist:
   ```sh
   ls -la ~/.gemini/config/plugins/antigravity-appshot
   cat ~/.gemini/config/plugins/antigravity-appshot/mcp_config.json
   ```
2. Smoke-test the MCP server directly in Terminal:
   ```sh
   printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}\n{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' \
     | /usr/bin/python3 ~/.gemini/config/plugins/antigravity-appshot/scripts/appshot_mcp.py
   ```
   You should see two JSON lines, with `appshot_latest`, `appshot_list`, `appshot_get`, and `appshot_diff` listed.
3. Open Antigravity → **Customizations / Plugins** and make sure **Antigravity Appshot** is toggled **ON**.
4. If MCP tools still don't appear, quit and reopen Antigravity once so the Language Server reloads `mcp_config.json`.

---

## 8. `--doctor` in Terminal Says Permissions Are Missing, Even Though Menu Bar App Works

**Why:** On macOS, when you run a binary from Terminal (e.g., `agy-appshot --doctor`), macOS attributes TCC permission checks to **Terminal.app** (or iTerm2 / Warp / Ghostty), not `Antigravity Appshot.app`.

**Fix:**
- Check real helper permissions using the menu bar icon → **Settings → Run Self-Check…**.
- If you also want `agy-appshot` run from Terminal to extract Accessibility text and capture windows directly, grant Accessibility & Screen Recording to your terminal app as well — or trigger captures via the global hotkey **Double Shift (`⇧+⇧`)** / **`⌃⌥A`** (which runs inside `Antigravity Appshot.app`).

---

## 9. Upgrading From an Earlier Local Prototype (`com.local.antigravity-appshot`)

If you previously installed an earlier prototype at `~/Applications/Antigravity Appshot.app` with bundle ID `com.local.antigravity-appshot`:

```sh
# Unload the legacy LaunchAgent if present
launchctl bootout "gui/$(id -u)/com.local.antigravity-appshot" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.local.antigravity-appshot.plist"

# Install the open-source release cleanly
./install.sh --replace-existing
```

Then remove the old **Antigravity Appshot** entry from System Settings → Privacy & Security (Accessibility and Screen Recording) and add the newly installed app.
