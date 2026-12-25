# The disk image for dmgbuild, which passes app (Orbit.app) and folder (this folder) in `defines`.
# background.tiff is drawn in CueFlip Serif by scripts/release/dmg/render.swift of the Deck repository, with Orbit's name.

import os

app, folder = defines["app"], defines["folder"]

files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents/Resources/Orbit.icns")
background = os.path.join(folder, "background.tiff")

format = "UDZO"
filesystem = "HFS+"

default_view = "icon-view"
# The picture is 902 x 739 and starts below the title bar, which is 28 points high before macOS 26 and 32 since.
# The window ends short of the picture's lower edge, so neither leaves an empty strip.
window_rect = ((290, 90), (902, 759))
icon_size = 128
text_size = 12
icon_locations = {"Orbit.app": (176, 383), "Applications": (726, 383)}
