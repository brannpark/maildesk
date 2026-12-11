#!/bin/zsh
# Makes "build/MailDesk Demo.app" from the last build and opens it: the same app under another
# bundle id, so it gets its own sandbox container. Its accounts, sign-ins and settings are
# separate from the MailDesk you use every day, and both can run at once. For screenshots and
# recordings with demo accounts only.
# Run ./build-app.sh first. Usage: ./Scripts/demo-app.sh
set -euo pipefail
cd "${0:A:h:h}"

src="build/MailDesk.app"
app="build/MailDesk Demo.app"
[[ -d "$src" ]] || { print -u2 "$src not found; run ./build-app.sh first"; exit 1; }

osascript -e 'tell application id "io.github.brannpark.MailDesk.demo" to quit' 2>/dev/null || true
for _ in {1..40}; do pgrep -f "/MailDesk Demo.app/Contents/MacOS/MailDesk" >/dev/null || break; sleep 0.25; done

rm -rf "$app"
ditto "$src" "$app"
# The name in the menu bar stays "MailDesk"; only the id (and so the container) differs.
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier io.github.brannpark.MailDesk.demo' "$app/Contents/Info.plist"
codesign --force --sign - --entitlements Resources/MailDesk.entitlements "$app"
open "$app"
print "Opened $app"
