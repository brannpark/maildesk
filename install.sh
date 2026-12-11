#!/bin/zsh
# Builds MailDesk.app and installs it, replacing an earlier copy.
# Usage: ./install.sh [--user] [--skip-build]
#   --user        install into ~/Applications instead of /Applications
#   --skip-build  install the existing build/MailDesk.app
set -euo pipefail
cd "$(dirname "$0")"

DEST=/Applications
BUILD=1
for arg in "$@"; do
  case "$arg" in
    --user) DEST="$HOME/Applications" ;;
    --skip-build) BUILD=0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

APP="build/MailDesk.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)"

(( BUILD )) && ./build-app.sh
[[ -d "$APP" ]] || { echo "$APP not found; run without --skip-build" >&2; exit 1; }

# Quit the running app first, so it isn't replaced while it runs; reopen it afterwards.
# Found by its path, not its name: "MailDesk Demo.app" (Scripts/demo-app.sh) runs the same binary.
RUNNING="/MailDesk.app/Contents/MacOS/MailDesk$"
WAS_RUNNING=0
if pgrep -f "$RUNNING" >/dev/null; then
  WAS_RUNNING=1
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" || true
  for _ in {1..40}; do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.25; done
  if pgrep -f "$RUNNING" >/dev/null; then
    echo "MailDesk is still running; quit it and run again" >&2
    exit 1
  fi
fi

mkdir -p "$DEST"
rm -rf "$DEST/MailDesk.app"
ditto "$APP" "$DEST/MailDesk.app"
echo "Installed to $DEST/MailDesk.app"

if (( WAS_RUNNING )); then
  open "$DEST/MailDesk.app"
  echo "Reopened MailDesk"
fi
