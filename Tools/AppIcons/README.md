# App icon artwork

`Artwork/` holds the 40 individually generated square source illustrations.
They use `style-reference.jpg` as the style reference: simple soft vector shapes,
subtle shading, restrained colors and minimal backgrounds. Compositions leave
room around faces, ears, horns, wings and tails. Minimal backgrounds fill every
edge and corner; no white frame or rounded mask is painted into the image.

Run `python3 Tools/AppIcons/export.py` from the repository root (requires Pillow).
It scales each entire source to an opaque 1024px app icon and a 256px preview.
It never crops or adds padding. iOS applies the home screen corner mask; the
settings view applies its own preview mask. If an animal is clipped in a source,
regenerate that source rather than zooming or cropping the export.

Frog is the primary app icon. The icons are being replaced one by one with the
owner's own wildlife photos (square crops of the photo, same export path);
so far: Buffalo. The rest still use the simple vector style.
All other names must match `AppIconChoice` in
`AnimalGuide/Views/AppIconPicker.swift`. The previous photo choices have been
removed, including their asset catalogs.
