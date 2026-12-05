#!/bin/bash
# Build a locally signed native macOS app bundle using Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

target=${1:?Usage: ./build.sh /absolute/path/Antigravity\ Appshot.app}
[[ "$target" = /* && ! -e "$target" ]] || {
    echo "Choose a new, absolute output path (must not already exist)." >&2
    exit 1
}
[[ "$(uname -s)" == Darwin ]] || {
    echo "Antigravity Appshot requires macOS." >&2
    exit 1
}
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install Apple's Command Line Tools first: xcode-select --install" >&2
    exit 1
fi

arch="$(uname -m)"
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"

xcrun swiftc \
    -O \
    -target "${arch}-apple-macos13.0" \
    -framework ScreenCaptureKit \
    -framework UniformTypeIdentifiers \
    Sources/*.swift \
    -o "$target/Contents/MacOS/AntigravityAppshot"

install -m 644 Info.plist "$target/Contents/Info.plist"
codesign --force --sign - "$target"
codesign --verify --strict "$target"
echo "Built and signed: $target"
