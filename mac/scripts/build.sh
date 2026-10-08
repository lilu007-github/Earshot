#!/bin/zsh
# Builds the program once and packages it twice, as signed app bundles:
#   build/Earshot.app            the full app
#   build/Hibiki.app             the simple subtitles app (同声字幕 in Chinese)
# The same binary decides which app it is from the bundle identifier (see AppLauncher.swift).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64

# Ship the binary without its symbol table: function and type names make it much easier to reverse-engineer.
# build/Earshot.dSYM keeps them for reading crash reports. (The binary still holds one absolute build path,
# FluidAudio's resource bundle; only its LuxTts voice reads that bundle, and Earshot doesn't use LuxTts.)
mkdir -p build
rm -rf build/Earshot.dSYM
dsymutil .build/arm64-apple-macosx/release/Earshot -o build/Earshot.dSYM
BINARY=build/.Earshot-stripped
cp .build/arm64-apple-macosx/release/Earshot "$BINARY"
strip "$BINARY"

IDENTITY="Earshot Local Signing"
KEYCHAIN="$HOME/Library/Keychains/earshot-signing.keychain-db"
PASSWORD_FILE="$HOME/Library/Application Support/Earshot/signing/keychain-password"
if [[ -f "$KEYCHAIN" && -f "$PASSWORD_FILE" ]]; then
    security unlock-keychain -p "$(cat "$PASSWORD_FILE")" "$KEYCHAIN"
fi

# package <bundle path> <bundle identifier> <name> [<Chinese name>]
package() {
    local APP="$1" BUNDLE_ID="$2" NAME="$3" CHINESE_NAME="${4:-}"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp "$BINARY" "$APP/Contents/MacOS/Earshot"
    cp Resources/Info.plist "$APP/Contents/Info.plist"
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate with: swift scripts/make-icon.swift
    cp -R Resources/*.lproj "$APP/Contents/Resources/"
    cp Resources/ThirdPartyNotices.txt "$APP/Contents/Resources/"   # licenses that require attribution
    if [[ "$BUNDLE_ID" != "com.luli.Earshot" ]]; then
        # Derived from Earshot's Info.plist so versions never drift; no earshot:// links or calendar access.
        local PLIST="$APP/Contents/Info.plist"
        /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PLIST"
        /usr/libexec/PlistBuddy -c "Set :CFBundleName $NAME" "$PLIST"
        /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $NAME" "$PLIST"
        /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$PLIST"
        /usr/libexec/PlistBuddy -c "Delete :NSCalendarsFullAccessUsageDescription" "$PLIST"
        /usr/libexec/PlistBuddy -c "Set :NSAudioCaptureUsageDescription $NAME turns audio playing on this Mac into subtitles." "$PLIST"
    fi
    if [[ -n "$CHINESE_NAME" ]]; then
        # Finder, the Dock and the menu bar show this name on a Chinese system.
        /usr/libexec/PlistBuddy -c "Add :LSHasLocalizedDisplayName bool true" "$APP/Contents/Info.plist"
        printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n' "$CHINESE_NAME" "$CHINESE_NAME" \
            > "$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
    fi
    # For distribution, EARSHOT_DEVELOPER_ID="Developer ID Application: <name> (<team>)" signs with Apple's
    # Developer ID: hardened runtime, a secure timestamp, and the entitlements it needs (Resources/Earshot.entitlements);
    # scripts/make-dmg.sh then notarizes. Otherwise sign with the stable local identity from
    # scripts/setup-signing.sh, so macOS keeps the app's permissions across rebuilds, or fall back to ad-hoc.
    if [[ -n "${EARSHOT_DEVELOPER_ID:-}" ]]; then
        codesign --force --options runtime --timestamp --entitlements Resources/Earshot.entitlements \
            --sign "$EARSHOT_DEVELOPER_ID" --identifier "$BUNDLE_ID" "$APP"
        echo "Built $APP (signed with Developer ID for distribution)"
    elif [[ -f "$KEYCHAIN" && -f "$PASSWORD_FILE" ]]; then
        codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
        echo "Built $APP (signed as \"$IDENTITY\")"
    else
        codesign --force --sign - "$APP"
        echo "Built $APP (ad-hoc signed; run scripts/setup-signing.sh so permissions survive rebuilds)"
    fi
}

package build/Earshot.app com.luli.Earshot Earshot
# The identifier and data folder still say EarshotSubtitles (its first name), so permissions and transcripts carry over.
rm -rf "build/Earshot Subtitles.app"
package build/Hibiki.app com.luli.EarshotSubtitles Hibiki 同声字幕
rm -f "$BINARY"
