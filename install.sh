#!/bin/bash
# Per-user installer for Antigravity Appshot (no sudo required).
# Installs:
#   1. ~/Applications/Antigravity Appshot.app (native menu-bar app + global hotkey ⇧+⇧ Double Shift)
#   2. ~/Library/LaunchAgents/io.github.anopows.antigravity-appshot.plist (start at login)
#   3. ~/.gemini/config/plugins/antigravity-appshot (Antigravity plugin + zero-dependency MCP server)
#   4. ~/.local/bin/agy-appshot (CLI wrapper)
set -euo pipefail
cd "$(dirname "$0")"

INSTALL_PLUGIN=1
INSTALL_CLI=1
INSTALL_LAUNCH_AGENT=1
REPLACE_EXISTING=0

for arg in "$@"; do
    case "$arg" in
        --no-plugin) INSTALL_PLUGIN=0 ;;
        --no-cli) INSTALL_CLI=0 ;;
        --no-launch-agent) INSTALL_LAUNCH_AGENT=0 ;;
        --replace-existing) REPLACE_EXISTING=1 ;;
        --help|-h)
            cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --no-plugin          Skip installing the Antigravity plugin (~/.gemini/config/plugins/antigravity-appshot)
  --no-cli             Skip installing the ~/.local/bin/agy-appshot CLI wrapper
  --no-launch-agent    Skip registering and starting the login LaunchAgent
  --replace-existing   Replace an existing app, plugin, or CLI wrapper with a different owner/bundle ID
  --help, -h           Show this help
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (use --help for usage)" >&2
            exit 2
            ;;
    esac
done

name="Antigravity Appshot"
label="io.github.anopows.antigravity-appshot"
apps="$HOME/Applications"
agents="$HOME/Library/LaunchAgents"
app="$apps/$name.app"
plist="$agents/$label.plist"
plugins_root="$HOME/.gemini/config/plugins"
plugin_dir="$plugins_root/antigravity-appshot"
plugin_marker=".managed-by"
cli_dir="$HOME/.local/bin"
cli_bin="$cli_dir/agy-appshot"
domain="gui/$(id -u)"
job="$domain/$label"

[[ "$(uname -s)" == Darwin ]] || {
    echo "This installer requires macOS." >&2
    exit 1
}
major="$(sw_vers -productVersion | cut -d. -f1)"
(( major >= 13 )) || {
    echo "macOS 13 (Ventura) or later is required." >&2
    exit 1
}
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install Apple's Command Line Tools with: xcode-select --install" >&2
    exit 1
fi
if ! /usr/bin/python3 -c 'import json, plistlib, pathlib' >/dev/null 2>&1; then
    echo "macOS /usr/bin/python3 is required for the installer and MCP server." >&2
    exit 1
fi

# --- Preflight ownership checks BEFORE mutating anything ---
if [[ -e "$app" || -L "$app" ]]; then
    existing_bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$existing_bid" != "$label" && "$REPLACE_EXISTING" -ne 1 ]]; then
        echo "An app with a different bundle ID (${existing_bid:-unknown}) already exists at: $app" >&2
        echo "Move it aside or re-run with --replace-existing to replace it." >&2
        exit 1
    fi
fi

if (( INSTALL_LAUNCH_AGENT )) && [[ -e "$plist" || -L "$plist" ]]; then
    existing_label="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist" 2>/dev/null || true)"
    if [[ "$existing_label" != "$label" ]]; then
        echo "A different login agent already uses $plist." >&2
        exit 1
    fi
fi

if (( INSTALL_PLUGIN )) && [[ -e "$plugin_dir" || -L "$plugin_dir" ]]; then
    if [[ -L "$plugin_dir" ]] || [[ "$(cat "$plugin_dir/$plugin_marker" 2>/dev/null || true)" != "$label" ]]; then
        if (( REPLACE_EXISTING != 1 )); then
            echo "An unmanaged Antigravity plugin already exists at: $plugin_dir" >&2
            echo "Move it aside, pass --no-plugin, or re-run with --replace-existing to replace it." >&2
            exit 1
        fi
    fi
fi

if (( INSTALL_CLI )) && [[ -e "$cli_bin" || -L "$cli_bin" ]]; then
    if [[ -L "$cli_bin" ]] || ! grep -q "# Managed by $label" "$cli_bin" 2>/dev/null; then
        if (( REPLACE_EXISTING != 1 )); then
            echo "An unmanaged CLI file or symlink already exists at: $cli_bin" >&2
            echo "Move it aside, pass --no-cli, or re-run with --replace-existing to replace it." >&2
            exit 1
        fi
    fi
fi

# --- Build & stage ALL requested components before swapping ---
mkdir -p "$apps" "$agents"
stage="$(mktemp -d "$apps/.$label.XXXXXXXX")"

wait_for_unload() {
    local attempt
    for ((attempt=0; attempt<50; attempt++)); do
        if ! launchctl print "$job" >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

was_loaded=0
swapping=0
new_app=0
new_plist=0
new_plugin=0
new_cli=0

cleanup() {
    result=$?
    trap - EXIT
    if (( result != 0 && swapping )); then
        if (( new_cli )); then
            rm -f "$cli_bin" || true
            if [[ -e "$stage/previous.cli" || -L "$stage/previous.cli" ]]; then
                mv "$stage/previous.cli" "$cli_bin" || true
            fi
        fi
        if (( new_plugin )); then
            rm -rf "$plugin_dir" || true
            if [[ -e "$stage/previous.plugin" || -L "$stage/previous.plugin" ]]; then
                mv "$stage/previous.plugin" "$plugin_dir" || true
            fi
        fi
        if (( new_plist )); then
            launchctl bootout "$job" >/dev/null 2>&1 || true
            wait_for_unload || true
            mv "$plist" "$stage/failed.plist" || true
        fi
        if (( new_app )); then
            mv "$app" "$stage/failed.app" || true
        fi
        if [[ -e "$stage/previous.app" || -L "$stage/previous.app" ]]; then
            mv "$stage/previous.app" "$app" || { echo "Recover previous app from $stage" >&2; exit 1; }
        fi
        if [[ -e "$stage/previous.plist" ]]; then
            mv "$stage/previous.plist" "$plist" || { echo "Recover previous agent from $stage" >&2; exit 1; }
        fi
        if (( was_loaded )); then
            launchctl bootstrap "$domain" "$plist" || true
        fi
    fi
    rm -rf -- "$stage"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

echo "Building $name.app..."
./build.sh "$stage/$name.app"
"$stage/$name.app/Contents/MacOS/AntigravityAppshot" --check-bundle >/dev/null

if (( INSTALL_LAUNCH_AGENT )); then
    /usr/bin/python3 - "$stage/agent.plist" "$label" "$app" <<'PY'
import plistlib, sys
from pathlib import Path

destination, label, app = sys.argv[1:]
payload = {
    "Label": label,
    "ProgramArguments": [str(Path(app) / "Contents/MacOS/AntigravityAppshot")],
    "RunAtLoad": True,
    "KeepAlive": False,
    "LimitLoadToSessionType": "Aqua",
    "ProcessType": "Interactive",
}
with open(destination, "wb") as stream:
    plistlib.dump(payload, stream)
PY
    plutil -lint "$stage/agent.plist" >/dev/null
fi

if (( INSTALL_PLUGIN )); then
    echo "Staging and verifying Antigravity plugin..."
    staged_plugin="$stage/plugin"
    mkdir -p "$staged_plugin/assets" "$staged_plugin/scripts" "$staged_plugin/skills/appshot"
    install -m 644 plugin/plugin.json "$staged_plugin/plugin.json"
    install -m 644 plugin/README.md "$staged_plugin/README.md"
    install -m 644 plugin/assets/logo.svg "$staged_plugin/assets/logo.svg"
    install -m 644 plugin/skills/appshot/SKILL.md "$staged_plugin/skills/appshot/SKILL.md"
    install -m 755 plugin/scripts/appshot_mcp.py "$staged_plugin/scripts/appshot_mcp.py"
    printf '%s\n' "$label" > "$staged_plugin/$plugin_marker"

    /usr/bin/python3 - "$staged_plugin/mcp_config.json" "$plugin_dir/scripts/appshot_mcp.py" <<'PY'
import json, sys
from pathlib import Path

config_path, final_script_path = sys.argv[1:]
cfg = {
    "mcpServers": {
        "antigravity-appshot": {
            "command": "/usr/bin/python3",
            "args": [str(Path(final_script_path))],
        }
    }
}
Path(config_path).write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
PY

    # Smoke-test staged MCP server before touching any installed files
    /usr/bin/python3 - "$staged_plugin/scripts/appshot_mcp.py" <<'PY'
import json, subprocess, sys

script = sys.argv[1]
reqs = (
    json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05"}}) + "\n"
    + json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list"}) + "\n"
)
proc = subprocess.run(["/usr/bin/python3", script], input=reqs, text=True, capture_output=True, check=True)
lines = [json.loads(line) for line in proc.stdout.splitlines() if line.strip()]
assert len(lines) == 2, f"Expected 2 JSON-RPC responses, got {len(lines)}"
tool_names = {t["name"] for t in lines[1]["result"]["tools"]}
assert {"appshot_latest", "appshot_list", "appshot_get", "appshot_diff"}.issubset(tool_names), f"Missing tools: {tool_names}"
PY
fi

if (( INSTALL_CLI )); then
    cat > "$stage/agy-appshot" <<'EOF'
#!/bin/bash
# Managed by io.github.anopows.antigravity-appshot
set -euo pipefail
APP_BIN="$HOME/Applications/Antigravity Appshot.app/Contents/MacOS/AntigravityAppshot"
if [[ ! -x "$APP_BIN" ]]; then
    echo "Antigravity Appshot.app not found at $APP_BIN" >&2
    exit 1
fi
if [[ $# -eq 0 ]]; then
    exec "$APP_BIN" --capture
fi
case "$1" in
    --doctor|--check-bundle|--version|-v|--help|-h|--capture)
        exec "$APP_BIN" "$@"
        ;;
    *)
        exec "$APP_BIN" --capture "$@"
        ;;
esac
EOF
    chmod 755 "$stage/agy-appshot"
fi

# --- Commit staged components atomically with rollback protection ---
if (( INSTALL_LAUNCH_AGENT )); then
    if launchctl print "$job" >/dev/null 2>&1; then
        launchctl bootout "$job"
        was_loaded=1
        swapping=1
        wait_for_unload
    fi
fi

swapping=1
if [[ -e "$app" || -L "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$stage/$name.app" "$app"
new_app=1

if (( INSTALL_LAUNCH_AGENT )); then
    if [[ -e "$plist" || -L "$plist" ]]; then mv "$plist" "$stage/previous.plist"; fi
    mv "$stage/agent.plist" "$plist"
    new_plist=1
    if launchctl print "$domain" >/dev/null 2>&1; then
        launchctl bootstrap "$domain" "$plist"
        launchctl print "$job" >/dev/null
    else
        echo "Note: No active GUI launchd session detected; LaunchAgent plist installed and will start on next macOS login."
    fi
fi

if (( INSTALL_PLUGIN )); then
    mkdir -p "$plugins_root"
    if [[ -e "$plugin_dir" || -L "$plugin_dir" ]]; then mv "$plugin_dir" "$stage/previous.plugin"; fi
    mv "$stage/plugin" "$plugin_dir"
    new_plugin=1
fi

if (( INSTALL_CLI )); then
    mkdir -p "$cli_dir"
    if [[ -e "$cli_bin" || -L "$cli_bin" ]]; then mv "$cli_bin" "$stage/previous.cli"; fi
    mv "$stage/agy-appshot" "$cli_bin"
    new_cli=1
fi
swapping=0

# Ensure private captures directory exists
mkdir -p "$HOME/.gemini/appshots"
chmod 700 "$HOME/.gemini/appshots"

echo ""
echo "Installation complete!"
echo "  App:     $app"
if (( INSTALL_LAUNCH_AGENT )); then
    echo "  Agent:   $plist"
fi
if (( INSTALL_PLUGIN )); then
    echo "  Plugin:  $plugin_dir"
fi
if (( INSTALL_CLI )); then
    echo "  CLI:     $cli_bin"
fi
echo ""
echo "Next steps (one-time macOS permissions):"
echo "  1. Click the camera viewfinder icon in your macOS menu bar → Settings → 'Permissions Status & Setup…'"
echo "  2. Enable 'Antigravity Appshot' in:"
echo "       • System Settings → Privacy & Security → Screen Recording"
echo "       • System Settings → Privacy & Security → Accessibility (or 'Device Control and Data Access')"
echo "  3. Press Double Shift (Left⇧+Right⇧) from any window (or switch to ⌃⌥A in the menu bar) to capture and beam it straight into Antigravity!"
echo ""
echo "Tip: Run '$app/Contents/MacOS/AntigravityAppshot --doctor' anytime to verify your setup."
