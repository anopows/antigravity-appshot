#!/bin/bash
# Build a locally signed native macOS app bundle using Apple's Command Line Tools.
# Set DEVELOPER_ID_APPLICATION (or CODESIGN_IDENTITY) to sign with a Developer ID
# certificate and Hardened Runtime; otherwise signs ad-hoc for local use.
set -euo pipefail
cd "$(dirname "$0")"

target=${1:?Usage: ./build.sh /absolute/path/Antigravity\ Appshot.app [--release]}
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

mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
executable="$target/Contents/MacOS/AntigravityAppshot"

case "${2:-}" in
    --release)
        for arch in arm64 x86_64; do
            xcrun swiftc \
                -O \
                -target "${arch}-apple-macos13.0" \
                -framework ScreenCaptureKit \
                -framework UniformTypeIdentifiers \
                Sources/*.swift \
                -o "${executable}.${arch}"
        done
        /usr/bin/lipo -create "${executable}.arm64" "${executable}.x86_64" -output "$executable"
        rm -- "${executable}.arm64" "${executable}.x86_64"
        ;;
    "")
        arch="$(uname -m)"
        xcrun swiftc \
            -O \
            -target "${arch}-apple-macos13.0" \
            -framework ScreenCaptureKit \
            -framework UniformTypeIdentifiers \
            Sources/*.swift \
            -o "$executable"
        ;;
    *)
        echo "Unknown build option: $2" >&2
        exit 1
        ;;
esac

install -m 644 Info.plist "$target/Contents/Info.plist"

if [[ "${2:-}" != --release ]]; then
    sign_identity="${DEVELOPER_ID_APPLICATION:-${CODESIGN_IDENTITY:-}}"
    if [[ -n "$sign_identity" ]]; then
        /usr/bin/codesign \
            --force \
            --options runtime \
            --timestamp \
            --entitlements Entitlements.plist \
            --sign "$sign_identity" \
            "$target"
        /usr/bin/codesign --verify --strict --verbose=2 "$target"
        echo "Built and Developer-ID signed: $target"
    else
        /usr/bin/codesign --force --sign - "$target"
        /usr/bin/codesign --verify --strict "$target"
        echo "Built and ad-hoc signed: $target"
    fi
fi
