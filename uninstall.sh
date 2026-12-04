#!/bin/bash
# Clean per-user uninstaller for Antigravity Appshot.
# Preserves ~/.gemini/appshots captures unless --purge-captures is passed.
set -euo pipefail

PURGE_CAPTURES=0
TOUCH_LAUNCH_AGENT=1

for arg in "$@"; do
    case "$arg" in
        --purge-captures) PURGE_CAPTURES=1 ;;
        --no-launch-agent) TOUCH_LAUNCH_AGENT=0 ;;
        --help|-h)
            cat <<'EOF'
Usage: ./uninstall.sh [options]

Options:
  --purge-captures   Also delete saved captures in ~/.gemini/appshots
  --no-launch-agent  Skip launchctl unload (useful for isolated tests)
  --help, -h         Show this help
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

name="Antigravity Appshot"
label="io.github.anopows.antigravity-appshot"
app="$HOME/Applications/$name.app"
plist="$HOME/Library/LaunchAgents/$label.plist"
plugin_dir="$HOME/.gemini/config/plugins/antigravity-appshot"
plugin_marker=".managed-by"
cli_bin="$HOME/.local/bin/agy-appshot"
captures_dir="$HOME/.gemini/appshots"
domain="gui/$(id -u)"
job="$domain/$label"

if [[ -e "$plist" ]]; then
    existing_label="$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist" 2>/dev/null || true)"
    if [[ "$existing_label" == "$label" ]]; then
        if (( TOUCH_LAUNCH_AGENT )) && launchctl print "$job" >/dev/null 2>&1; then
            launchctl bootout "$job" || true
            echo "Stopped LaunchAgent: $job"
        fi
        rm -f "$plist"
        echo "Removed LaunchAgent plist: $plist"
    else
        echo "Skipped $plist (different LaunchAgent label: ${existing_label:-unknown})"
    fi
fi

if [[ -e "$app" && ! -L "$app" ]]; then
    existing_bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$existing_bid" == "$label" ]]; then
        rm -rf "$app"
        echo "Removed app: $app"
    else
        echo "Skipped $app (different bundle ID: ${existing_bid:-unknown})"
    fi
fi

if [[ -d "$plugin_dir" && ! -L "$plugin_dir" ]]; then
    if [[ "$(cat "$plugin_dir/$plugin_marker" 2>/dev/null || true)" == "$label" ]]; then
        rm -rf "$plugin_dir"
        echo "Removed Antigravity plugin: $plugin_dir"
    else
        echo "Skipped $plugin_dir (not managed by $label)"
    fi
fi

if [[ -f "$cli_bin" && ! -L "$cli_bin" ]] && grep -q "# Managed by $label" "$cli_bin" 2>/dev/null; then
    rm -f "$cli_bin"
    echo "Removed CLI wrapper: $cli_bin"
fi

if (( PURGE_CAPTURES )); then
    if [[ -d "$captures_dir" && ! -L "$captures_dir" ]]; then
        rm -rf "$captures_dir"
        echo "Purged captures folder: $captures_dir"
    fi
else
    if [[ -d "$captures_dir" ]]; then
        echo "Kept existing captures in $captures_dir (pass --purge-captures to remove them)."
    fi
fi

echo "Uninstall complete. You can also remove 'Antigravity Appshot' from System Settings → Privacy & Security."
