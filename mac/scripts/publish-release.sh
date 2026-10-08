#!/bin/zsh
# Publishes the DMGs made by scripts/make-dmg.sh as a GitHub release in the public releases repository, with
# latest.json, which installed copies read to offer the update (UpdateChecker). Only the DMGs are public; the
# source stays in the private repository. Needs the GitHub CLI signed in (gh auth login) and the public
# repository created once (gh repo create lilu007-github/Earshot-releases --public).
#   ./scripts/publish-release.sh            publish build/*-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")/.."

RELEASES="lilu007-github/Earshot-releases"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/Earshot.app/Contents/Info.plist)
for FILE in "build/Earshot-$VERSION.dmg" "build/Hibiki-$VERSION.dmg" build/latest.json; do
    if [[ ! -f "$FILE" ]]; then
        echo "Missing $FILE: run scripts/make-dmg.sh --build first" >&2
        exit 1
    fi
done
if ! grep -q "\"version\": \"$VERSION\"" build/latest.json; then
    echo "build/latest.json is for another version: run scripts/make-dmg.sh again" >&2
    exit 1
fi

# The release notes are this version's section of the changelog.
NOTES=$(awk -v v="## $VERSION " 'index($0, v) == 1 {found = 1; next} found && /^## / {exit} found' CHANGELOG.en.md)
gh release create "v$VERSION" "build/Earshot-$VERSION.dmg" "build/Hibiki-$VERSION.dmg" build/latest.json \
    --repo "$RELEASES" --title "Earshot $VERSION" --notes "${NOTES:-Earshot $VERSION}"
echo "Published Earshot $VERSION to https://github.com/$RELEASES/releases"
