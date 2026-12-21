#!/bin/bash
# Builds Speakeasy.app and puts it in Applications. install.sh runs this for you; run it
# again after moving this folder or changing anything in app/.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
APPS="${SPEAKEASY_APPS:-/Applications}"
[ -w "$APPS" ] || APPS="$HOME/Applications"
mkdir -p "$APPS"
APP="$APPS/Speakeasy.app"
# never replace some other app that happens to be called Speakeasy
if [ -e "$APP" ] && [ "$(defaults read "$APP/Contents/Info" CFBundleIdentifier 2>/dev/null)" != local.speakeasy ]; then
  echo "There's already a different app called Speakeasy in $APPS. Move or rename it, then run this again."; exit 1
fi

# find a Python 3 that has mlx-whisper installed
PY=""
for cand in "$DIR/.venv/bin/python3" "$(command -v python3)" /opt/homebrew/bin/python3 /usr/local/bin/python3; do
  if [ -x "$cand" ] && "$cand" -c "import mlx_whisper" 2>/dev/null; then PY="$cand"; break; fi
done
if [ -z "$PY" ]; then echo "The speech software isn't installed yet. Run:  bash install.sh"; exit 1; fi
if ! xcrun --find swiftc >/dev/null 2>&1; then echo "Apple's command line tools are missing. Run:  xcode-select --install"; exit 1; fi

NEW="$(mktemp -d)/Speakeasy.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
xcrun swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -o "$NEW/Contents/MacOS/Speakeasy" "$DIR/app/Speakeasy.swift" "$DIR/app/MeetingTap.swift"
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
set_key NSAudioCaptureUsageDescription "To listen to multiple speakers, Speakeasy turns what the other people on your call say into text. Nothing is recorded or sent anywhere."
set_key NSDocumentsFolderUsageDescription "Speakeasy keeps your writing in the Speakeasy folder in Documents."
set_key LDPython "$PY"
set_key LDProject "$DIR"
plutil -insert NSHighResolutionCapable -bool YES "$PLIST"
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$PLIST"
codesign --force -s - "$NEW" 2>/dev/null

rm -rf "$APP" "$DIR/Speakeasy.app"   # the second is where older versions put it
mv "$NEW" "$APP"
touch "$APP"
mdimport "$APP" 2>/dev/null || true   # ask Spotlight to list it now, so it can be found by name
echo "Built: $APP"
