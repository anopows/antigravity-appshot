#!/bin/bash
# Run on the release Mac with a Developer ID Application identity and a notarytool profile.
set -euo pipefail
cd "$(dirname "$0")/.."

out=${1:?Usage: scripts/prepare-signed-release.sh /new/absolute/output-directory}
: "${DEVELOPER_ID_APPLICATION:?Set DEVELOPER_ID_APPLICATION to the signing identity}"
: "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID to its ten-character Team ID}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile name}"
[[ "$out" = /* && ! -e "$out" ]] || { echo "Choose a new absolute output directory." >&2; exit 1; }

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
mkdir -p "$out"
app="$out/Antigravity Appshot.app"

./build.sh "$app" --release
/usr/bin/codesign \
    --force \
    --options runtime \
    --timestamp \
    --entitlements Entitlements.plist \
    --sign "$DEVELOPER_ID_APPLICATION" \
    "$app"
scripts/verify-release-app.sh "$app" "$APPLE_TEAM_ID" "$version"
"$app/Contents/MacOS/AntigravityAppshot" --check-bundle

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$out/notary-submission.zip"
xcrun notarytool submit "$out/notary-submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$out/notary-result.json"
/usr/bin/python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); sys.exit(0 if d.get("status") == "Accepted" else 1)' "$out/notary-result.json"

xcrun stapler staple "$app"
xcrun stapler validate "$app"
scripts/verify-release-app.sh "$app" "$APPLE_TEAM_ID" "$version"
/usr/sbin/spctl --assess --type execute "$app"

archive="$out/Antigravity-Appshot-macOS.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
/usr/bin/python3 - "$version" "$APPLE_TEAM_ID" "$archive" "$out/signed-release.json" <<'PY'
import hashlib, json, sys
from pathlib import Path

version, team_id, archive, manifest = sys.argv[1:]
sha256 = hashlib.sha256(Path(archive).read_bytes()).hexdigest()
Path(manifest).write_text(json.dumps({"version": version, "teamID": team_id, "sha256": sha256}, indent=2) + "\n")
PY
echo "Prepared $archive and $out/signed-release.json"
