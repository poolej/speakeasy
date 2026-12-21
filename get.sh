#!/bin/bash
# Installs or updates Speakeasy. Paste this line into Terminal:
#   curl -fsSL https://raw.githubusercontent.com/poolej/speakeasy/main/get.sh | bash
# It puts Speakeasy in ~/Speakeasy (your writing goes in Documents/Speakeasy) and the app in
# Applications. Running it again updates Speakeasy and never touches your writing.
set -e

main() {
  REPO="${SPEAKEASY_REPO:-https://github.com/poolej/speakeasy.git}"
  stop() { echo; echo "$1"; exit 1; }
  [ "$(uname -m)" = arm64 ] || stop "This Mac has an Intel processor. Speakeasy needs Apple silicon (M1 or later)."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "This Mac has macOS $(sw_vers -productVersion). Speakeasy needs macOS 14 or later."

  # Apple's command line tools (git and the Swift compiler)
  tools() { xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1 && xcrun --find git >/dev/null 2>&1; }
  if ! tools; then
    xcode-select --install >/dev/null 2>&1 || true
    echo "Speakeasy needs Apple's command line tools. A window has opened: click Install and agree."
    echo "This can take 10 to 30 minutes. This window carries on by itself when it's done."
    for i in $(seq 1 480); do tools && break; sleep 15; done
    tools || stop "The command line tools still aren't installed. Once they are, paste the install line again."
  fi

  # where it goes: an existing Speakeasy's folder, or ~/Speakeasy
  DEST="$SPEAKEASY_DIR"
  if [ -z "$DEST" ]; then
    for app in /Applications/Speakeasy.app "$HOME/Applications/Speakeasy.app"; do
      d="$(defaults read "$app/Contents/Info" LDProject 2>/dev/null || true)"
      [ -n "$d" ] && [ -f "$d/server.py" ] && { DEST="$d"; break; }
    done
  fi
  DEST="${DEST:-$HOME/Speakeasy}"

  if [ -d "$DEST/.git" ]; then
    echo "Updating Speakeasy in $DEST"
    # quit it first; quitting saves what's on screen
    if [ -z "$SPEAKEASY_TEST" ] && pgrep -qx Speakeasy; then
      osascript -e 'tell application id "local.speakeasy" to quit' >/dev/null 2>&1 || true
      for i in $(seq 1 30); do pgrep -qx Speakeasy || break; sleep 1; done
      pgrep -qx Speakeasy && stop "Speakeasy is still open. Quit it, then paste the install line again."
    fi
    git -C "$DEST" pull -q --ff-only || stop "Speakeasy couldn't be updated. Your writing is safe in $HOME/Documents/Speakeasy."
  elif [ -e "$DEST" ]; then
    stop "There's already a folder at $DEST that isn't Speakeasy. Move or rename it, then paste the install line again."
  else
    echo "Downloading Speakeasy to $DEST"
    git clone -q "$REPO" "$DEST"
  fi
  bash "$DEST/install.sh"
}

main "$@" < /dev/null
