#!/bin/zsh
# Publishes the DMGs made by scripts/make-dmg.sh as a GitHub release in the public releases repository, with
# latest.json, which installed copies read to offer the update (UpdateChecker). Only the DMGs are public; the
# source stays in the private repository. Needs the GitHub CLI signed in (gh auth login) and the public
# repository created once (gh repo create lilu007-github/Earshot-releases --public).
#   ./scripts/publish-release.sh            publish build/*-<version>.dmg
# EARSHOT_BUILD_DIR reads the apps, DMGs, and latest.json from somewhere other than build/ (the tests use it).
set -euo pipefail
cd "$(dirname "$0")/.."

RELEASES="lilu007-github/Earshot-releases"
BUILD="${EARSHOT_BUILD_DIR:-build}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$BUILD/Earshot.app/Contents/Info.plist")
for FILE in "$BUILD/Earshot-$VERSION.dmg" "$BUILD/Hibiki-$VERSION.dmg" "$BUILD/latest.json"; do
    if [[ ! -f "$FILE" ]]; then
        echo "Missing $FILE: run scripts/make-dmg.sh --build first" >&2
        exit 1
    fi
done
if ! grep -q "\"version\": \"$VERSION\"" "$BUILD/latest.json"; then
    echo "$BUILD/latest.json is for another version: run scripts/make-dmg.sh again" >&2
    exit 1
fi
# A DMG made before the current build would ship the previous build under this version's tag, which GitHub
# won't let us reuse: after every build.sh, make-dmg.sh has to run again. build.sh rewrites Info.plist each time.
for NAME in Earshot Hibiki; do
    if [[ "$BUILD/$NAME.app/Contents/Info.plist" -nt "$BUILD/$NAME-$VERSION.dmg" ]]; then
        echo "$BUILD/$NAME.app is newer than $BUILD/$NAME-$VERSION.dmg: run scripts/make-dmg.sh again" >&2
        exit 1
    fi
done
# What goes out should be what is committed and pushed, so the tag can be matched to the source later.
if [[ -n "$(git status --porcelain)" ]]; then
    echo "Uncommitted changes: commit them (and push) before publishing" >&2
    exit 1
fi
if [[ "$(git rev-parse HEAD)" != "$(git rev-parse '@{upstream}' 2>/dev/null)" ]]; then
    echo "HEAD isn't pushed: run git push before publishing" >&2
    exit 1
fi

# The release notes are this version's section of the changelog.
NOTES=$(awk -v v="## $VERSION " 'index($0, v) == 1 {found = 1; next} found && /^## / {exit} found' CHANGELOG.en.md)
gh release create "v$VERSION" "build/Earshot-$VERSION.dmg" "build/Hibiki-$VERSION.dmg" build/latest.json \
    --repo "$RELEASES" --title "Earshot $VERSION" --notes "${NOTES:-Earshot $VERSION}"
echo "Published Earshot $VERSION to https://github.com/$RELEASES/releases"
