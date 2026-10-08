#!/bin/zsh
# Packages each app into its own disk image, build/Earshot-<version>.dmg and build/Hibiki-<version>.dmg,
# each with a link to Applications to drag it onto and the install notes (docs/INSTALL.md, docs/INSTALL.en.md).
#   ./scripts/make-dmg.sh           package the apps already built
#   ./scripts/make-dmg.sh --build   run scripts/build.sh first
# EARSHOT_DMG_DIR puts the images somewhere other than build/ (the tests use it).
# Locally signed apps aren't trusted by other Macs: Gatekeeper asks the user to allow them once (docs/INSTALL.md).
# To open with no warning, build with EARSHOT_DEVELOPER_ID (see build.sh) and set EARSHOT_NOTARY_PROFILE to a
# notarytool keychain profile, made once with:
#   xcrun notarytool store-credentials earshot --apple-id <Apple ID> --team-id <team> --password <app-specific password>
# Each image is then signed, sent to Apple to notarize (a few minutes), and stapled.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--build" ]]; then
    ./scripts/build.sh
fi
for APP in build/Earshot.app build/Hibiki.app; do
    if [[ ! -d "$APP" ]]; then
        echo "Missing $APP: run scripts/build.sh first, or pass --build" >&2
        exit 1
    fi
done

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/Earshot.app/Contents/Info.plist)
OUT_DIR="${EARSHOT_DMG_DIR:-build}"
mkdir -p "$OUT_DIR"

# image <app name>: build/<name>.app → $OUT_DIR/<name>-<version>.dmg
image() {
    local NAME="$1"
    local DMG="$OUT_DIR/$NAME-$VERSION.dmg"
    local STAGE
    STAGE=$(mktemp -d)
    # ditto keeps the code signature intact.
    ditto "build/$NAME.app" "$STAGE/$NAME.app"
    ln -s /Applications "$STAGE/Applications"
    cp docs/INSTALL.md "$STAGE/安装说明.txt"
    cp docs/INSTALL.en.md "$STAGE/How to Install.txt"
    cp Resources/ThirdPartyNotices.txt "$STAGE/Third-Party Notices.txt"
    rm -f "$DMG"
    hdiutil create -quiet -volname "$NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
    rm -rf "$STAGE"
    if [[ -n "${EARSHOT_NOTARY_PROFILE:-}" ]]; then
        if [[ -z "${EARSHOT_DEVELOPER_ID:-}" ]]; then
            echo "EARSHOT_NOTARY_PROFILE needs EARSHOT_DEVELOPER_ID too (and the apps built with it)" >&2
            exit 1
        fi
        codesign --force --timestamp --sign "$EARSHOT_DEVELOPER_ID" "$DMG"
        xcrun notarytool submit "$DMG" --keychain-profile "$EARSHOT_NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    fi
    echo "Made $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
}

image Earshot
image Hibiki

# The release feed the app reads to offer updates (UpdateChecker); scripts/publish-release.sh uploads it.
RELEASES="lilu007-github/Earshot-releases"
printf '{"version": "%s", "url": "https://github.com/%s/releases/download/v%s/Earshot-%s.dmg"}\n' \
    "$VERSION" "$RELEASES" "$VERSION" "$VERSION" > "$OUT_DIR/latest.json"
echo "Made $OUT_DIR/latest.json"
