# dmgbuild settings for the DELOS Mac disk image (tools/dmg.sh). Window: variant B of the owner's choice (2026-12-16):
# the DELOS wordmark, a glass plate with a chevron, both icons centred on the window's height. background.tiff holds the
# 660 x 400 pt image at @1x and @2x; it is rendered from the app's own contour background, palette and fonts.
import os

app = defines["app"]  # noqa: F821 (dmgbuild passes -D app=...)
files = [app]
symlinks = {"Applications": "/Applications"}
background = "tools/dmg/background.tiff"  # tools/dmg.sh runs from the repository root
format = "UDZO"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
window_rect = ((200, 200), (660, 428))
default_view = "icon-view"
icon_size = 128
text_size = 13
# the icons' centres: they sit on the window's vertical centre, left and right of the chevron
icon_locations = {os.path.basename(app): (174, 200), "Applications": (486, 200)}
