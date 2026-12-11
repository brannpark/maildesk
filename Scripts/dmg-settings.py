# dmgbuild settings for MailDesk.dmg: a Finder window with the app on the left and an
# Applications link on the right, to drag it into. Used by Scripts/make-dmg.sh.
#
# The background is a plain colour: on macOS 26 Finder showed no background picture from a
# dmgbuild image (APFS or HFS+, TIFF or PNG, in .background/ or not), while a colour works, and on
# a light one Finder draws the icon names dark, readable in dark mode too.
import os.path

application = defines.get("app", "build/MailDesk.app")  # noqa: F821 (provided by dmgbuild)
appname = os.path.basename(application)

format = "ULFO"  # LZFSE: smaller than zlib, opens on macOS 10.11 and later
filesystem = "HFS+"
size = None  # computed from the contents

files = [application]
symlinks = {"Applications": "/Applications"}

icon = "Resources/AppIcon.icns"  # the mounted volume's icon
background = "#f5f5f7"

window_rect = ((200, 120), (640, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False

arrange_by = None
icon_size = 128
text_size = 13
icon_locations = {
    appname: (170, 190),
    "Applications": (470, 190),
}
