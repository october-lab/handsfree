#!/bin/bash
# One command to build a signed, notarized DMG on this Mac.
#
#   scripts/release.sh                  release the current version
#   scripts/release.sh --bump patch     1.0.3 -> 1.0.4 (also: minor, major), then release
#   scripts/release.sh --version 1.2.0  set an exact version, then release
#   scripts/release.sh --tag            also commit the version change and tag it (vX.Y.Z)
#   scripts/release.sh --test           test DMG: development signing, no notarization
#   scripts/release.sh setup            one-time: save the notarization login in the keychain
#   scripts/release.sh check            only check the setup, build nothing
#
# Options can be combined: scripts/release.sh --bump patch --tag
# Stops on the first error. See docs/RELEASE.md.
set -euo pipefail

SCHEME="handsfree"
PROJECT="handsfree.xcodeproj"
APP_NAME="Handsfree"
TEAM_ID="MXPWZQSK3D"
NOTARY_PROFILE="AC_NOTARY"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PBXPROJ="$ROOT/$PROJECT/project.pbxproj"
BUILD="$ROOT/build/release"
ARCHIVE="$BUILD/$SCHEME.xcarchive"
EXPORT="$BUILD/export"
STAGING="$BUILD/dmg"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$ROOT"

step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
fail() { printf '\n\033[31mError:\033[0m %s\n' "$1" >&2; exit 1; }

# MARK: - Arguments

COMMAND="release"
TEST_MODE=false
TAG=false
BUMP=""
NEW_VERSION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        setup|check) COMMAND="$1" ;;
        --test) TEST_MODE=true ;;
        --tag) TAG=true ;;
        --bump) BUMP="${2:-}"; shift ;;
        --version) NEW_VERSION="${2:-}"; shift ;;
        -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) fail "unknown option: $1 (see --help)" ;;
    esac
    shift
done

# MARK: - Version (MARKETING_VERSION in the project is the one place it lives)

current_version() {
    awk -F' = ' '/MARKETING_VERSION = / { gsub(/[; ]/, "", $2); print $2; exit }' "$PBXPROJ"
}

current_build() {
    awk -F' = ' '/CURRENT_PROJECT_VERSION = / { gsub(/[; ]/, "", $2); print $2; exit }' "$PBXPROJ"
}

bumped() {
    local IFS=.
    read -r major minor patch <<< "$1"
    minor=${minor:-0}
    patch=${patch:-0}
    case "$2" in
        major) echo "$((major + 1)).0.0" ;;
        minor) echo "$major.$((minor + 1)).0" ;;
        patch) echo "$major.$minor.$((patch + 1))" ;;
        *) fail "--bump takes major, minor or patch" ;;
    esac
}

set_version() {
    local build=$(( $(current_build) + 1 ))
    sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $1;/g" "$PBXPROJ"
    sed -i '' -E "s/CURRENT_PROJECT_VERSION = [^;]+;/CURRENT_PROJECT_VERSION = $build;/g" "$PBXPROJ"
    ok "version $1 (build $build)"
}

# MARK: - Checks

developer_id() {
    security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ { print $2; exit }'
}

any_identity() {
    security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }'
}

notary_ready() {
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1
}

check_setup() {
    step "Checking setup"
    [[ -d "$DEVELOPER_DIR" ]] || fail "Xcode not found at $DEVELOPER_DIR"
    ok "Xcode: $(xcodebuild -version | head -1)"

    if $TEST_MODE; then
        IDENTITY=$(any_identity)
        [[ -n "$IDENTITY" ]] || fail "no signing certificate in the keychain"
        ok "signing: $IDENTITY"
        return
    fi

    IDENTITY=$(developer_id)
    [[ -n "$IDENTITY" ]] || fail "no 'Developer ID Application' certificate.
  Xcode → Settings → Accounts → your team → Manage Certificates → + → Developer ID Application.
  (Needs the paid Apple Developer Program.) Or run with --test for a local DMG."
    ok "signing: $IDENTITY"

    notary_ready || fail "notarization login '$NOTARY_PROFILE' not saved yet. Run: scripts/release.sh setup"
    ok "notarization login: $NOTARY_PROFILE"

    if $TAG || [[ -n "$BUMP$NEW_VERSION" ]]; then
        [[ -z "$(git status --porcelain -- . ':!*xcuserdata*')" ]] \
            || fail "uncommitted changes. Commit or stash them first, so the release matches the code."
        ok "git: clean on $(git branch --show-current)"
    fi
}

# MARK: - setup

if [[ "$COMMAND" == "setup" ]]; then
    step "Save the notarization login (one time)"
    echo "  You need an app-specific password: appleid.apple.com → Sign-In and Security → App-Specific Passwords."
    read -r -p "  Apple ID email: " APPLE_ID
    [[ -n "$APPLE_ID" ]] || fail "no Apple ID given"
    xcrun notarytool store-credentials "$NOTARY_PROFILE" --apple-id "$APPLE_ID" --team-id "$TEAM_ID"
    ok "saved as '$NOTARY_PROFILE' in your keychain"
    exit 0
fi

check_setup
[[ "$COMMAND" == "check" ]] && { step "Ready to release $(current_version)"; exit 0; }

# MARK: - Release

if [[ -n "$NEW_VERSION" || -n "$BUMP" ]]; then
    step "Version"
    [[ -n "$NEW_VERSION" ]] || NEW_VERSION=$(bumped "$(current_version)" "$BUMP")
    [[ "$NEW_VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || fail "version must look like 1.2 or 1.2.3"
    set_version "$NEW_VERSION"
fi

VERSION=$(current_version)
[[ -n "$VERSION" ]] || fail "could not read MARKETING_VERSION"
DMG="$BUILD/$APP_NAME-$VERSION.dmg"
START=$(date +%s)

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

if ! $TEST_MODE; then
    step "6. Notarize (usually 1–5 minutes)"
    RESULT=$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)
    SUBMISSION=$(plutil -extract id raw - <<< "$RESULT" 2>/dev/null || true)
    STATUS=$(plutil -extract status raw - <<< "$RESULT" 2>/dev/null || true)
    if [[ "$STATUS" != "Accepted" ]]; then
        echo "  Apple said: ${STATUS:-no answer}. Log:"
        [[ -n "$SUBMISSION" ]] && xcrun notarytool log "$SUBMISSION" --keychain-profile "$NOTARY_PROFILE" || true
        fail "notarization failed"
    fi
    ok "accepted ($SUBMISSION)"

    step "7. Staple"
    xcrun stapler staple "$DMG"

    step "8. Gatekeeper check"
    spctl -a -t open --context context:primary-signature -v "$DMG"
fi

if $TAG; then
    step "Tag v$VERSION"
    if [[ -n "$(git status --porcelain -- "$PBXPROJ")" ]]; then
        git commit -q -m "Release $VERSION" -- "$PBXPROJ"
        ok "committed version change"
    fi
    git tag -a "v$VERSION" -m "$APP_NAME $VERSION"
    ok "tagged v$VERSION (push with: git push --follow-tags)"
fi

shasum -a 256 "$DMG" | awk '{ print $1 }' > "$DMG.sha256"
step "Done in $(( $(date +%s) - START ))s"
echo "  $DMG"
$TEST_MODE && echo "  (test build: not notarized; other Macs will warn)"
open -R "$DMG"
