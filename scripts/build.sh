#!/bin/zsh
# Builds the program once and packages it twice, as signed app bundles:
#   build/Earshot.app            the full app
#   build/Earshot Subtitles.app  the simple app for Japanese video with Chinese subtitles
# The same binary decides which app it is from the bundle identifier (see AppLauncher.swift).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64

IDENTITY="Earshot Local Signing"
KEYCHAIN="$HOME/Library/Keychains/earshot-signing.keychain-db"
PASSWORD_FILE="$HOME/Library/Application Support/Earshot/signing/keychain-password"
if [[ -f "$KEYCHAIN" && -f "$PASSWORD_FILE" ]]; then
    security unlock-keychain -p "$(cat "$PASSWORD_FILE")" "$KEYCHAIN"
fi

# package <bundle path> <bundle identifier> <name>
package() {
    local APP="$1" BUNDLE_ID="$2" NAME="$3"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
    cp .build/arm64-apple-macosx/release/Earshot "$APP/Contents/MacOS/Earshot"
    cp Resources/Info.plist "$APP/Contents/Info.plist"
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate with: swift scripts/make-icon.swift
    cp -R Resources/*.lproj "$APP/Contents/Resources/"
    if [[ "$BUNDLE_ID" != "com.luli.Earshot" ]]; then
        # Derived from Earshot's Info.plist so versions never drift; no earshot:// links or calendar access.
        local PLIST="$APP/Contents/Info.plist"
        /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$PLIST"
        /usr/libexec/PlistBuddy -c "Set :CFBundleName $NAME" "$PLIST"
        /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $NAME" "$PLIST"
        /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$PLIST"
        /usr/libexec/PlistBuddy -c "Delete :NSCalendarsFullAccessUsageDescription" "$PLIST"
        /usr/libexec/PlistBuddy -c "Set :NSAudioCaptureUsageDescription $NAME turns Japanese audio playing on this Mac into Chinese subtitles." "$PLIST"
    fi
    # Sign with the stable local identity from scripts/setup-signing.sh, so macOS keeps the app's
    # permissions across rebuilds. Without it, fall back to an ad-hoc signature.
    if [[ -f "$KEYCHAIN" && -f "$PASSWORD_FILE" ]]; then
        codesign --force --sign "$IDENTITY" --identifier "$BUNDLE_ID" "$APP"
        echo "Built $APP (signed as \"$IDENTITY\")"
    else
        codesign --force --sign - "$APP"
        echo "Built $APP (ad-hoc signed; run scripts/setup-signing.sh so permissions survive rebuilds)"
    fi
}

package build/Earshot.app com.luli.Earshot Earshot
package "build/Earshot Subtitles.app" com.luli.EarshotSubtitles "Earshot Subtitles"
