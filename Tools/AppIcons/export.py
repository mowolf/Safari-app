"""Crop the owner's wildlife photos into iOS app icons. Requires Pillow.

    python3 Tools/AppIcons/export.py "/path/to/photo folder" [Name ...]

The photos are not in the repository. Each icon is a square crop of one photo, written as an
opaque 1024px app icon and a 256px preview. iOS applies the corner mask.
"""
from pathlib import Path
import json, sys
from PIL import Image, ImageOps

# Name: (photo file stem, crop centre x, centre y as fractions of the photo,
#        side as a fraction of the short edge; above 1 pads with black)
CROPS = {
    'Frog': ('ibxmzf11080291', .475, .53, .42),
    'Buffalo': ('ibxmmw15829243', .45, .5, .62),
    'Lion': ('ibxmab11076750', .6, .42, .6),
    'Elephant': ('ibxmab09942913', .57, .5, 1),
    'Bear': ('ibxmzf16145954', .52, .5, 1),
    'Chimpanzee': ('ibxmmw15542616', .46, .5, 1),
    'Steenbok': ('ibxmab11727821', .56, .5, 1),
    'Horse': ('ibxmab04576798', .34, .555, .68),
    'Chameleon': ('ibxmmw15503140', .485, .5, 1.14),
    'Peacock': ('ibxmmw06967987', .41, .345, .5),
    'Shoebill': ('ibxmab15337270', .5, .38, 1),
    'Kingfisher': ('ibxmab15337388', .42, .5, .9),
    'Hummingbird': ('ibxmzf11512289', .49, .5, .76),
    'Puffin': ('ibxmzf16146221', .52, .5, 1),
    'Grasshopper': ('ibxmmw05096766', .53, .5, .5),
}
PRIMARY = 'Frog'
ASSETS = Path(__file__).resolve().parents[2] / 'AnimalGuide/Assets.xcassets'

def crop(photo, cx, cy, side):
    side *= min(photo.size)
    x, y = cx * photo.width - side / 2, cy * photo.height - side / 2
    if side <= min(photo.size):
        x, y = max(0, min(x, photo.width - side)), max(0, min(y, photo.height - side))
    return photo.crop((round(x), round(y), round(x + side), round(y + side)))

def contents(images):
    return json.dumps({'images': images, 'info': {'author': 'xcode', 'version': 1}}, indent=2) + '\n'

def export(source, names):
    for name in names:
        stem, *box = CROPS[name]
        photo = ImageOps.exif_transpose(Image.open(Path(source) / f'{stem}.jpg')).convert('RGB')
        tile = crop(photo, *box)
        folder = ASSETS / ('AppIcon.appiconset' if name == PRIMARY else f'AppIcon-{name}.appiconset')
        folder.mkdir(exist_ok=True)
        tile.resize((1024, 1024), Image.Resampling.LANCZOS).save(folder / f'{name}.png')
        (folder / 'Contents.json').write_text(contents([{'filename': f'{name}.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}]))
        preview = ASSETS / 'IconPreviews' / f'AppIconPreview-{name}.imageset'
        preview.mkdir(exist_ok=True)
        tile.resize((256, 256), Image.Resampling.LANCZOS).save(preview / f'{name}.jpg', quality=95)
        (preview / 'Contents.json').write_text(contents([{'filename': f'{name}.jpg', 'idiom': 'universal'}]))

if __name__ == '__main__':
    export(sys.argv[1], sys.argv[2:] or list(CROPS))
