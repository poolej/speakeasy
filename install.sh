#!/bin/bash
# Sets up Local Dictation on this Mac. Run it with:  bash install.sh
# Everything goes in this folder, apart from the speech model and a copy of Python, which go
# in your home folder (~/.cache/huggingface and ~/.local/share/uv). Safe to run again.
set -e
cd "$(dirname "$0")"
stop() { echo; echo "$1"; exit 1; }

[ "$(uname -m)" = arm64 ] || stop "This Mac has an Intel processor. Local Dictation needs Apple silicon (M1 or later)."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "This Mac has macOS $(sw_vers -productVersion). Local Dictation needs macOS 14 or later."
if ! xcrun --find swiftc >/dev/null 2>&1; then
  xcode-select --install 2>/dev/null || true
  stop "Apple's command line tools are needed first. Click Install in the window that opened, wait for it to finish, then run this again."
fi

echo "1 of 3  Installing the speech software (a few minutes)"
UV="$(command -v uv || true)"
if [ -z "$UV" ]; then
  [ -x .tools/bin/uv ] || { /usr/bin/python3 -m venv .tools; .tools/bin/python3 -m pip install -q --disable-pip-version-check uv; }
  UV=.tools/bin/uv
fi
# a Python of its own, so nothing else on the Mac can break it
.venv/bin/python3 -c "" 2>/dev/null || "$UV" venv -q --clear --python 3.13 .venv
"$UV" pip install -q --python .venv/bin/python3 -r requirements.txt

echo "2 of 3  Downloading the speech model (about 1.6 GB, one time only)"
.venv/bin/python3 -c 'from huggingface_hub import snapshot_download; snapshot_download("mlx-community/whisper-large-v3-turbo")'

echo "3 of 3  Building the app"
bash make_app.sh
echo
echo "Done. Drag Local Dictation from the Finder window to the Dock, then click it."
[ -n "$NO_REVEAL" ] || open -R "Local Dictation.app"
