#!/bin/bash
# release-direct.sh — Build the notarized direct-download release of Editorio.
#
# This is the build that Homebrew installs. It is signed with the Apple
# Developer ID certificate and notarized by Apple, so Gatekeeper opens it
# without a warning. The Mac App Store build uses a different path
# (see the Apple Distribution certificate), not this script.
#
# Usage:
#   scripts/release-direct.sh                 # build, sign, notarize, staple, zip
#   scripts/release-direct.sh --skip-notarize # build and sign only (local test)
#
# Requirements:
#   - Xcode, the "Developer ID Application" certificate in the login keychain
#   - Rust via rustup, with the aarch64-apple-darwin and x86_64-apple-darwin targets
#   - A notarytool keychain profile named by NOTARY_PROFILE (default: editorio-notary).
#     Create it once with:
#       xcrun notarytool store-credentials editorio-notary \
#         --key ~/.appstoreconnect/private_keys/AuthKey_XXXXXXXXXX.p8 \
#         --key-id XXXXXXXXXX --issuer <issuer-uuid>
#
# Output:
#   build/release/Editorio-<version>.zip  — the artifact for the GitHub release
#   build/release/Editorio-<version>.zip.sha256 — its checksum, for the Homebrew cask

set -euo pipefail
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-6RWUGJA7A2}"
NOTARY_PROFILE="${NOTARY_PROFILE:-editorio-notary}"
SKIP_NOTARIZE=0
[ "${1:-}" = "--skip-notarize" ] && SKIP_NOTARIZE=1

OUT="build/release"
ARCHIVE="$OUT/Editorio.xcarchive"
EXPORT="$OUT/export"
PLIST="$OUT/ExportOptions-DeveloperID.plist"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> [1/6] Rust core"
./EditorioCore/build.sh

echo "==> [2/6] Archive"
xcodebuild -project Editorio/Editorio.xcodeproj -scheme Editorio \
    -configuration Release -archivePath "$ARCHIVE" \
    -destination "generic/platform=macOS" \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGN_IDENTITY="Developer ID Application" \
    CODE_SIGN_STYLE=Manual \
    OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime" \
    archive

echo "==> [3/6] Export"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><false/>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
    -exportOptionsPlist "$PLIST" -allowProvisioningUpdates

APP="$EXPORT/Editorio.app"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
echo "    Editorio $VERSION (build $BUILD), $(lipo -archs "$APP/Contents/MacOS/Editorio")"

if [ "$SKIP_NOTARIZE" = "1" ]; then
    echo "==> Skipping notarization (--skip-notarize)"
    ZIP="$OUT/Editorio-$VERSION-unnotarized.zip"
    ditto -c -k --keepParent --sequesterRsrc "$APP" "$ZIP"
    echo "==> Done: $ZIP (NOT notarized — local testing only)"
    exit 0
fi

echo "==> [4/6] Notarize"
SUBMIT="$OUT/Editorio-$VERSION-submit.zip"
ditto -c -k --keepParent --sequesterRsrc "$APP" "$SUBMIT"
xcrun notarytool submit "$SUBMIT" --keychain-profile "$NOTARY_PROFILE" --wait
rm -f "$SUBMIT"

echo "==> [5/6] Staple and verify"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl -a -vvv -t install "$APP"

echo "==> [6/6] Package"
ZIP="$OUT/Editorio-$VERSION.zip"
ditto -c -k --keepParent --sequesterRsrc "$APP" "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"

cat <<EOF

==> Done
    Artifact: $ZIP
    Version:  $VERSION (build $BUILD)

Next:
  gh release create v$VERSION "$ZIP" --title "Editorio $VERSION" --notes-file <notes>
  then update the sha256 and version in the Homebrew cask:
  https://github.com/crnc3vic/homebrew-tap/blob/main/Casks/editorio.rb
EOF
