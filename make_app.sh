#!/bin/bash
# Builds "Local Dictation.app" in this folder. install.sh runs this for you; run it again
# after moving the folder or changing anything in app/.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/Local Dictation.app"

# find a Python 3 that has mlx-whisper installed
PY=""
for cand in "$DIR/.venv/bin/python3" "$(command -v python3)" /opt/homebrew/bin/python3 /usr/local/bin/python3; do
  if [ -x "$cand" ] && "$cand" -c "import mlx_whisper" 2>/dev/null; then PY="$cand"; break; fi
done
if [ -z "$PY" ]; then echo "The speech software isn't installed yet. Run:  bash install.sh"; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then echo "Apple's command line tools are missing. Run:  xcode-select --install"; exit 1; fi

NEW="$(mktemp -d)/Local Dictation.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 -o "$NEW/Contents/MacOS/LocalDictation" "$DIR/app/LocalDictation.swift"
cp "$DIR/app/icon.icns" "$NEW/Contents/Resources/icon.icns"
PLIST="$NEW/Contents/Info.plist"
plutil -create xml1 "$PLIST"
set_key() { plutil -insert "$1" -string "$2" "$PLIST"; }
set_key CFBundleName "Local Dictation"
set_key CFBundleExecutable LocalDictation
set_key CFBundleIdentifier local.local-dictation
set_key CFBundlePackageType APPL
set_key CFBundleIconFile icon
set_key CFBundleShortVersionString 2.0
set_key CFBundleVersion 2
set_key LSMinimumSystemVersion 14.0
set_key NSMicrophoneUsageDescription "Local Dictation turns what you say into text. Your voice stays on this Mac."
set_key LDPython "$PY"
set_key LDProject "$DIR"
plutil -insert NSHighResolutionCapable -bool YES "$PLIST"
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$PLIST"
codesign --force -s - "$NEW" 2>/dev/null

rm -rf "$APP"
mv "$NEW" "$APP"
touch "$APP"
echo "Built: $APP"
