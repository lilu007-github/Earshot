#!/bin/zsh
# Builds Earshot and wraps it in a signed .app bundle at build/Earshot.app.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64

APP=build/Earshot.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/arm64-apple-macosx/release/Earshot "$APP/Contents/MacOS/Earshot"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate with: swift scripts/make-icon.swift
cp -R Resources/*.lproj "$APP/Contents/Resources/"

# Sign with the stable local identity from scripts/setup-signing.sh, so macOS keeps Earshot's permissions
# across rebuilds. Without it, fall back to an ad-hoc signature (permissions may be asked for again).
IDENTITY="Earshot Local Signing"
KEYCHAIN="$HOME/Library/Keychains/earshot-signing.keychain-db"
PASSWORD_FILE="$HOME/Library/Application Support/Earshot/signing/keychain-password"
if [[ -f "$KEYCHAIN" && -f "$PASSWORD_FILE" ]]; then
    security unlock-keychain -p "$(cat "$PASSWORD_FILE")" "$KEYCHAIN"
    codesign --force --sign "$IDENTITY" --identifier com.luli.Earshot "$APP"
    echo "Built $APP (signed as \"$IDENTITY\")"
else
    codesign --force --sign - "$APP"
    echo "Built $APP (ad-hoc signed; run scripts/setup-signing.sh so permissions survive rebuilds)"
fi
