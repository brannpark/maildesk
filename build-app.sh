#!/bin/zsh
# Assembles build/MailDesk.app (Apple silicon). Scripts/make-dmg.sh packs it for a release.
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
# SwiftPM records the deployment target (14.0) as the SDK the binary was built with too, and
# macOS runs an app built with an older SDK in its old look (no Liquid Glass on macOS 26). The
# SDK it is designed and tested with goes back in.
vtool -set-build-version macos 14.0 26.0 -replace -output "$app/Contents/MacOS/MailDesk" "$app/Contents/MacOS/MailDesk"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# The app's languages (Bundle.main: SwiftUI's text and String(localized:) look there); macOS
# picks the first of the user's languages found, else English (CFBundleDevelopmentRegion).
for lproj in Resources/Localizations/*.lproj; do
  install -d "$app/Contents/Resources/${lproj:t}"
  install -m 644 "$lproj"/*.strings "$app/Contents/Resources/${lproj:t}/"
done

# Ad-hoc signature: enough for the sandbox and entitlements, not notarized. An ad-hoc
# signature's designated requirement is otherwise its code hash, so each build is another app
# to macOS: Notification Center then can't hand a click on an earlier build's notification to
# this one (it just removes the notification). The bundle id keeps it the same app.
codesign --force --sign - --entitlements Resources/MailDesk.entitlements \
  -r='designated => identifier "io.github.brannpark.MailDesk"' "$app"
print "Built $app"

if [[ "${1:-}" == "--install" ]]; then
  ./install.sh --skip-build
fi
