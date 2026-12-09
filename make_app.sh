#!/bin/bash
# Builds "Local Dictation.app" in this folder. Run it once on each Mac, after installing
# the requirements (see README.md). The app must stay in this folder: it starts server.py
# from here.
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/Local Dictation.app"

# find a Python 3 that has mlx-whisper installed
PY=""
for cand in "$(command -v python3)" /opt/homebrew/bin/python3 /usr/local/bin/python3 \
            /Library/Frameworks/Python.framework/Versions/Current/bin/python3 /usr/bin/python3; do
  if [ -x "$cand" ] && "$cand" -c "import mlx_whisper" 2>/dev/null; then PY="$cand"; break; fi
done
if [ -z "$PY" ]; then
  echo "Couldn't find a Python with mlx-whisper installed. Run:  python3 -m pip install -r requirements.txt"
  exit 1
fi
echo "Using Python: $PY"

rm -rf "$APP"
sed "s|__PYTHON__|$PY|" "$DIR/app/LocalDictation.applescript" > "$DIR/.app_build.applescript"
osacompile -o "$APP" "$DIR/.app_build.applescript"
rm "$DIR/.app_build.applescript"
cp "$DIR/app/icon.icns" "$APP/Contents/Resources/applet.icns"
rm -f "$APP/Contents/Resources/Assets.car"
/usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP/Contents/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string local.local-dictation" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :NSAppleEventsUsageDescription 'Local Dictation finds your open dictation window in Chrome so it can bring it to the front.'" "$APP/Contents/Info.plist"
codesign --force -s - "$APP"
touch "$APP"
echo "Built: $APP"
echo "Drag it to your Dock. The first click may ask to let it control Google Chrome; allow it."
