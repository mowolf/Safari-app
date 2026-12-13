# App icons

The app icons are square crops of the owner's wildlife photos. The photos themselves are not in
the repository; `export.py` lists which photo each icon uses and where it is cropped.

Run `python3 Tools/AppIcons/export.py "/path/to/photo folder"` from the repository root
(requires Pillow) to regenerate every icon, or append names to regenerate only those. It writes an
opaque 1024px app icon and a 256px preview per animal. iOS applies the home screen corner mask; the
settings view applies its own preview mask, so keep faces, horns and beaks clear of the corners.

Frog is the primary app icon. All names must match `AppIconChoice` in
`AnimalGuide/Views/AppIconPicker.swift`.
