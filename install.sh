#!/bin/bash
# Sets up Speakeasy on this Mac. Run it with:  bash install.sh
# Everything goes in this folder, apart from the app (in Applications), the speech model and a
# copy of Python (in ~/.cache/huggingface and ~/.local/share/uv). Safe to run again.
set -e
cd "$(dirname "$0")"
stop() { echo; echo "$1"; exit 1; }

[ "$(uname -m)" = arm64 ] || stop "This Mac has an Intel processor. Speakeasy needs Apple silicon (M1 or later)."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "This Mac has macOS $(sw_vers -productVersion). Speakeasy needs macOS 14 or later."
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

echo "2 of 3  Getting the speech model (a 1.6 GB download the first time only)"
.venv/bin/python3 -c 'from huggingface_hub import snapshot_download; snapshot_download("mlx-community/whisper-large-v3-turbo")'

echo "3 of 3  Building the app"
OUT="$(bash make_app.sh)"
APP="${OUT##*Built: }"
echo
echo "Done. Speakeasy is in $(dirname "$APP"), and your writing will be kept in $HOME/Documents/Speakeasy"
echo "To keep it in the Dock: right-click its Dock icon, then Options, then Keep in Dock."
[ -n "$NO_REVEAL" ] || open "$APP"
