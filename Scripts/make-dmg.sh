#!/bin/zsh
# Packs build/MailDesk.app into MailDesk.dmg: a Finder window to drag the app into Applications.
# Run ./build-app.sh first. Run from anywhere: ./Scripts/make-dmg.sh
#
# The window's layout lives in the image's .DS_Store. Making it through Finder (AppleScript) is
# unreliable without a logged-in screen, as on CI, so dmgbuild writes it directly. It is
# installed, at a fixed version, into a virtual environment under build/.
set -euo pipefail
cd "${0:A:h:h}"

app="build/MailDesk.app"
[[ -d "$app" ]] || { print -u2 "$app not found; run ./build-app.sh first"; exit 1; }

venv="build/dmg-venv"
if [[ ! -x "$venv/bin/dmgbuild" ]]; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install --quiet --disable-pip-version-check "dmgbuild==1.6.5"
fi

rm -f MailDesk.dmg
"$venv/bin/dmgbuild" -s Scripts/dmg-settings.py -D app="$app" "MailDesk" MailDesk.dmg
print "Made MailDesk.dmg"
