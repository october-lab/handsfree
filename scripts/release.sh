#!/bin/bash
# Builds a signed, notarized DMG of the app.
#
#   scripts/release.sh          full release: Developer ID signing, notarization, stapling
#   scripts/release.sh --test   local test DMG: signed with your development certificate,
#                               not notarized. Opens on this Mac; other Macs will warn.
#
# Stops on the first error. See docs/RELEASE.md for the one-time setup.
set -euo pipefail

SCHEME="handsfree"
PROJECT="handsfree.xcodeproj"
APP_NAME="Handsfree"
NOTARY_PROFILE="AC_NOTARY"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build/release"
ARCHIVE="$BUILD/$SCHEME.xcarchive"
EXPORT="$BUILD/export"
STAGING="$BUILD/dmg"

TEST_MODE=false
[[ "${1:-}" == "--test" ]] && TEST_MODE=true

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$ROOT"

step() { printf '\n==> %s\n' "$1"; }
fail() { printf '\nError: %s\n' "$1" >&2; exit 1; }

# Version comes from the target's MARKETING_VERSION, the one place it is set.
VERSION=$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release -showBuildSettings 2>/dev/null \
    | awk -F' = ' '/ MARKETING_VERSION = / { print $2; exit }')
[[ -n "$VERSION" ]] || fail "could not read MARKETING_VERSION"
DMG="$BUILD/$APP_NAME-$VERSION.dmg"

if $TEST_MODE; then
    IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }')
    [[ -n "$IDENTITY" ]] || fail "no signing certificate found"
else
    IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ { print $2; exit }')
    [[ -n "$IDENTITY" ]] || fail "no 'Developer ID Application' certificate. See docs/RELEASE.md, or run with --test."
fi

rm -rf "$BUILD"
mkdir -p "$BUILD"

step "1. Archive (Release) $APP_NAME $VERSION"
xcodebuild archive -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -archivePath "$ARCHIVE" -destination "generic/platform=macOS" -quiet

step "2. Export"
if $TEST_MODE; then
    mkdir -p "$EXPORT"
    cp -R "$ARCHIVE/Products/Applications/$SCHEME.app" "$EXPORT/"
else
    xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
        -exportOptionsPlist "$ROOT/scripts/ExportOptions.plist" -quiet
fi
APP="$EXPORT/$SCHEME.app"
[[ -d "$APP" ]] || fail "exported app not found at $APP"

step "3. Verify app signature"
codesign --verify --deep --strict --verbose=2 "$APP"

step "4. Build DMG"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/$APP_NAME.app"
if command -v create-dmg >/dev/null 2>&1; then
    create-dmg --volname "$APP_NAME" --app-drop-link 420 160 --icon "$APP_NAME.app" 140 160 \
        --window-size 560 340 "$DMG" "$STAGING"
else
    ln -s /Applications "$STAGING/Applications"
    hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG" -quiet
fi

step "5. Sign DMG"
codesign --sign "$IDENTITY" --timestamp "$DMG"

if $TEST_MODE; then
    step "Test DMG ready (not notarized): $DMG"
    exit 0
fi

step "6. Notarize"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait

step "7. Staple"
xcrun stapler staple "$DMG"

step "8. Gatekeeper check"
spctl -a -t open --context context:primary-signature -v "$DMG"

step "Release ready: $DMG"
