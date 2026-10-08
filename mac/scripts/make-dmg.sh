#!/bin/zsh
# Packages build/Earshot.app and build/Hibiki.app into build/Earshot-<version>.dmg, with a link to
# Applications to drag them onto and the install notes (docs/INSTALL.md, docs/INSTALL.en.md).
#   ./scripts/make-dmg.sh           package the apps already built
#   ./scripts/make-dmg.sh --build   run scripts/build.sh first
# EARSHOT_DMG_DIR puts the .dmg somewhere other than build/ (the tests use it).
# The apps carry the local signing identity, which other Macs don't trust: Gatekeeper asks the user to allow
# them once (docs/INSTALL.md). Opening without a warning needs a Developer ID and notarization.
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
DMG="$OUT_DIR/Earshot-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

# ditto keeps the code signatures intact.
ditto build/Earshot.app "$STAGE/Earshot.app"
ditto build/Hibiki.app "$STAGE/Hibiki.app"
ln -s /Applications "$STAGE/Applications"
cp docs/INSTALL.md "$STAGE/安装说明.txt"
cp docs/INSTALL.en.md "$STAGE/How to Install.txt"

mkdir -p "$OUT_DIR"
rm -f "$DMG"
hdiutil create -quiet -volname "Earshot $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
echo "Made $DMG ($(du -h "$DMG" | cut -f1))"
