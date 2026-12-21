#!/bin/bash
# Builds "Speakeasy.app" in this folder. install.sh runs this for you; run it again
# after moving the folder or changing anything in app/.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/Speakeasy.app"

# find a Python 3 that has mlx-whisper installed
PY=""
for cand in "$DIR/.venv/bin/python3" "$(command -v python3)" /opt/homebrew/bin/python3 /usr/local/bin/python3; do
  if [ -x "$cand" ] && "$cand" -c "import mlx_whisper" 2>/dev/null; then PY="$cand"; break; fi
done
if [ -z "$PY" ]; then echo "The speech software isn't installed yet. Run:  bash install.sh"; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then echo "Apple's command line tools are missing. Run:  xcode-select --install"; exit 1; fi

NEW="$(mktemp -d)/Speakeasy.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o "$NEW/Contents/MacOS/Speakeasy" "$DIR/app/Speakeasy.swift"
# macOS 26 rounds the corners of icons itself; earlier versions need them already rounded
ICON=icon.icns; [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || ICON=icon_macos15.icns
cp "$DIR/app/$ICON" "$NEW/Contents/Resources/icon.icns"
PLIST="$NEW/Contents/Info.plist"
plutil -create xml1 "$PLIST"
set_key() { plutil -insert "$1" -string "$2" "$PLIST"; }
set_key CFBundleName "Speakeasy"
set_key CFBundleExecutable Speakeasy
set_key CFBundleIdentifier local.speakeasy
set_key CFBundlePackageType APPL
set_key CFBundleIconFile icon
set_key CFBundleShortVersionString 2.0
set_key CFBundleVersion 2
set_key LSMinimumSystemVersion 14.0
set_key NSMicrophoneUsageDescription "Speakeasy turns what you say into text. Your voice stays on this Mac."
set_key LDPython "$PY"
set_key LDProject "$DIR"
plutil -insert NSHighResolutionCapable -bool YES "$PLIST"
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$PLIST"
codesign --force -s - "$NEW" 2>/dev/null

rm -rf "$APP"
mv "$NEW" "$APP"
touch "$APP"
echo "Built: $APP"
