#!/bin/bash
# Builds, notarizes and publishes Digues for Mac, then updates the Sparkle appcast the app reads.
#
#   scripts/mac-release.sh <notes.md>              release HEAD (must be pushed) on GitHub
#   scripts/mac-release.sh --dry-run <notes.md>    build the working tree into build/mac-release, no GitHub
#   scripts/mac-release.sh --appcast <tag>         rebuild and upload the appcast for an existing release
#
# The version comes from the Mac target's MARKETING_VERSION; the build number is one above both the
# last Mac release and the project's CURRENT_PROJECT_VERSION (BUILD=<n> overrides it).
# Needs: build/asc (signing keychain, ASC key), Secrets.xcconfig, gh, and the Sparkle key in 1Password.
set -euo pipefail

REPO=mguellsegarra/digues
FEED_TAG=mac-appcast
IDENTITY="Developer ID Application: Marc Guell Segarra (6626TRP9F2)"
PROFILE="Digues Mac Developer ID"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ASC=$ROOT/build/asc
KEYCHAIN=$ASC/digues-sign.keychain-db
OUT=$ROOT/build/mac-release
SPARKLE_BIN=$ROOT/build/dd-mac/SourcePackages/artifacts/sparkle/Sparkle/bin
LOCAL_FEED=http://127.0.0.1:8777/

die() { echo "mac-release: $*" >&2; exit 1; }

sparkle_key() {
    export OP_SERVICE_ACCOUNT_TOKEN="${OP_SERVICE_ACCOUNT_TOKEN:-$(cat ~/.config/op/service-account-token)}"
    "$(command -v op || echo /opt/homebrew/bin/op)" read "op://Agents/Digues Sparkle EdDSA key/credential"
}

notarize() {
    xcrun notarytool submit "$1" --key "$ASC/AuthKey_2DXPXPJP49.p8" --key-id 2DXPXPJP49 \
        --issuer "$(cat "$ASC/issuer")" --wait | tee "$OUT/notary.log"
    grep -q "status: Accepted" "$OUT/notary.log" || die "notarization of $1 was not accepted"
}

# Markdown bullets and paragraphs to the HTML Sparkle shows in its update window.
notes_html() {
    python3 -I -c '
import html, sys
out, items = [], []
def flush():
    if items: out.append("<ul>" + "".join(f"<li>{i}</li>" for i in items) + "</ul>"); items.clear()
for line in open(sys.argv[1], encoding="utf-8").read().splitlines():
    line = line.strip()
    if line.startswith(("- ", "* ")): items.append(html.escape(line[2:]))
    else:
        flush()
        if line: out.append(f"<p>{html.escape(line)}</p>")
flush()
print("\n".join(out))' "$1"
}

# appcast <tag> <dmg> <notes.md> <url-prefix>: adds the release to the feed, keeping older entries.
appcast() {
    local tag=$1 dmg=$2 notes=$3 prefix=$4 dir=$OUT/appcast
    rm -rf "$dir" && mkdir -p "$dir"
    [[ $prefix == "$LOCAL_FEED" ]] || gh release download "$FEED_TAG" -R "$REPO" -p appcast.xml -D "$dir" 2>/dev/null || true
    cp "$dmg" "$dir/"
    notes_html "$notes" >"$dir/$(basename "${dmg%.dmg}").html"
    sparkle_key | "$SPARKLE_BIN/generate_appcast" --ed-key-file - --embed-release-notes \
        --download-url-prefix "$prefix" -o "$dir/appcast.xml" "$dir"
    grep -q "sparkle:edSignature" "$dir/appcast.xml" || die "appcast has no signature"
    [[ $prefix == "$LOCAL_FEED" ]] && return
    gh release view "$FEED_TAG" -R "$REPO" >/dev/null 2>&1 \
        || gh release create "$FEED_TAG" -R "$REPO" --latest=false --title "Digues for Mac update feed" \
            --notes "The appcast Digues for Mac reads to find updates. Download the app from the latest release."
    gh release upload "$FEED_TAG" "$dir/appcast.xml" -R "$REPO" --clobber
    echo "appcast updated for $tag"
}

[[ -x $SPARKLE_BIN/generate_appcast ]] || die "missing Sparkle tools; build the Mac app once to fetch the package"

if [[ ${1:-} == --appcast ]]; then
    TAG=${2:?tag}
    mkdir -p "$OUT/download"
    rm -f "$OUT/download"/*.dmg
    gh release download "$TAG" -R "$REPO" -p '*.dmg' -D "$OUT/download"
    gh release view "$TAG" -R "$REPO" --json body -q .body >"$OUT/download/notes.md"
    appcast "$TAG" "$(ls "$OUT"/download/*.dmg)" "$OUT/download/notes.md" "https://github.com/$REPO/releases/download/$TAG/"
    exit 0
fi

DRY=false
if [[ ${1:-} == --dry-run ]]; then DRY=true; shift; fi
NOTES=$(cd "$(dirname "${1:?notes.md}")" && pwd)/$(basename "$1")
[[ -s $NOTES ]] || die "empty release notes"
[[ -f $ROOT/Secrets.xcconfig ]] || die "missing Secrets.xcconfig"

cd "$ROOT"
settings=$(xcodebuild -showBuildSettings -project Digues.xcodeproj -scheme 'Digues Mac' -configuration Release 2>/dev/null)
VERSION=$(awk '$1 == "MARKETING_VERSION" { print $3; exit }' <<<"$settings")
PROJECT_BUILD=$(awk '$1 == "CURRENT_PROJECT_VERSION" { print $3; exit }' <<<"$settings")
LAST_BUILD=$(gh release list -R "$REPO" -L 100 --json tagName -q '.[].tagName' | sed -n 's/^mac-v.*-\([0-9]*\)$/\1/p' | sort -n | tail -1)
BUILD=${BUILD:-$(( (${LAST_BUILD:-0} > PROJECT_BUILD ? ${LAST_BUILD:-0} : PROJECT_BUILD) + 1 ))}
TAG=mac-v$VERSION-$BUILD
DMG_NAME=Digues-$VERSION-$BUILD.dmg
echo "Digues for Mac $VERSION ($BUILD), tag $TAG"

SRC=$ROOT
if ! $DRY; then
    gh release list -R "$REPO" -L 100 --json tagName -q '.[].tagName' | grep -q "^mac-v$VERSION-" \
        && die "a release of $VERSION exists; move the Mac MARKETING_VERSION first"
    git fetch -q origin
    git merge-base --is-ancestor HEAD origin/main || die "HEAD is not on origin/main; push it first"
    SRC=$(mktemp -d)/digues
    git worktree add -q --detach "$SRC" HEAD
    cp Secrets.xcconfig "$SRC/"
fi

rm -rf "$OUT/app" "$OUT/dmg" && mkdir -p "$OUT/app" "$OUT/dmg"
KEYCHAINS=$(security list-keychains -d user | tr -d '"')
cleanup() {
    # shellcheck disable=SC2086
    security list-keychains -d user -s $KEYCHAINS
    if [[ $SRC != "$ROOT" ]]; then git -C "$ROOT" worktree remove --force "$SRC"; fi
}
trap cleanup EXIT
# shellcheck disable=SC2086
security list-keychains -d user -s $KEYCHAINS "$KEYCHAIN"
security unlock-keychain -p "$(cat "$ASC/kc-pass")" "$KEYCHAIN"

xcodebuild -project "$SRC/Digues.xcodeproj" -scheme 'Digues Mac' -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$SRC/build/dd-release" \
    CURRENT_PROJECT_VERSION="$BUILD" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" \
    PROVISIONING_PROFILE_SPECIFIER="$PROFILE" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    "OTHER_CODE_SIGN_FLAGS=--keychain $KEYCHAIN --timestamp" build -quiet
APP=$OUT/app/Digues.app
ditto "$SRC/build/dd-release/Build/Products/Release/Digues.app" "$APP"
# Xcode signs Sparkle.framework but not its nested helpers; notarization needs each one on Developer ID.
SPARKLE=$APP/Contents/Frameworks/Sparkle.framework/Versions/B
sign() { codesign -f -s "$IDENTITY" --keychain "$KEYCHAIN" -o runtime --timestamp "$@"; }
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
codesign -d --entitlements - --xml "$APP" >"$OUT/app/entitlements.plist"
sign --entitlements "$OUT/app/entitlements.plist" "$APP"
codesign --verify --deep --strict "$APP"
[[ $(/usr/libexec/PlistBuddy -c "Print :KlipyAPIKey" "$APP/Contents/Info.plist") ]] || die "built app has no GIF keys"
[[ $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist") == "$BUILD" ]] || die "wrong build number"

ditto -c -k --keepParent "$APP" "$OUT/app/Digues.zip"
notarize "$OUT/app/Digues.zip"
xcrun stapler staple "$APP"

cp -R "$APP" "$OUT/dmg/"
ln -s /Applications "$OUT/dmg/Applications"
DMG=$OUT/$DMG_NAME
rm -f "$DMG"
hdiutil create -quiet -volname Digues -srcfolder "$OUT/dmg" -ov -format UDZO "$DMG"
codesign --sign "$IDENTITY" --keychain "$KEYCHAIN" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
spctl -a -t open --context context:primary-signature -v "$DMG" 2>&1 | grep -q "Notarized Developer ID" \
    || die "Gatekeeper does not accept the disk image"

if $DRY; then
    appcast "$TAG" "$DMG" "$NOTES" "$LOCAL_FEED"
    echo "dry run: $DMG and $OUT/appcast/appcast.xml (serve $OUT/appcast at $LOCAL_FEED)"
    exit 0
fi

BODY=$OUT/body.md
{
    cat "$NOTES"
    echo
    echo "Requires macOS 26 or later on a Mac with Apple silicon. Download the disk image, open it and drag Digues into Applications."
    echo
    echo "Version $VERSION, build $BUILD. Signed with Developer ID and notarized by Apple."
} >"$BODY"
gh release create "$TAG" "$DMG" -R "$REPO" --target "$(git rev-parse HEAD)" --latest \
    --title "Digues for Mac $VERSION" --notes-file "$BODY"
appcast "$TAG" "$DMG" "$NOTES" "https://github.com/$REPO/releases/download/$TAG/"
