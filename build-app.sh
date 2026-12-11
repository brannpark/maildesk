#!/bin/zsh
# Assembles build/MailDesk.app (Apple silicon) and MailDesk.zip.
# `swift build` alone is not enough: notifications, mailto: and the sandbox need a signed bundle.
# Usage: ./build-app.sh [--install]   (--install hands over to ./install.sh)
set -euo pipefail
cd "${0:A:h}"

swift build --configuration release --arch arm64
bin_dir="$(swift build --configuration release --arch arm64 --show-bin-path)"

app="build/MailDesk.app"
rm -rf "$app"
install -d "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_dir/MailDesk" "$app/Contents/MacOS/MailDesk"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"

# Ad-hoc signature: enough for the sandbox and entitlements, not notarized.
codesign --force --sign - --entitlements Resources/MailDesk.entitlements "$app"
print "Built $app"

rm -f MailDesk.zip
ditto -c -k --keepParent "$app" MailDesk.zip
print "Zipped MailDesk.zip"

if [[ "${1:-}" == "--install" ]]; then
  ./install.sh --skip-build
fi
