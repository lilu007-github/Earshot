#!/bin/zsh
# Builds Earshot and wraps it in a signed .app bundle at build/Earshot.app.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64

APP=build/Earshot.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/arm64-apple-macosx/release/Earshot "$APP/Contents/MacOS/Earshot"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signature: enough for local use. macOS may ask for permissions again after each rebuild.
codesign --force --sign - "$APP"
echo "Built $APP"
