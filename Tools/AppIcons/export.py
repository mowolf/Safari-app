"""Export supplied contact sheet to iOS assets. Requires Pillow.

The source tiles are ~150px; 1024px output is upscaled, not original hi-res art.
Replace reference.jpg with original individual artwork for release quality.
"""
from pathlib import Path
import json
from PIL import Image

NAMES = '''Lion Tiger Leopard Wolf Fox Bear PolarBear Panda
Elephant Rhino Giraffe Zebra Hippo Buffalo Moose Deer
Orca HumpbackWhale BlueWhale Dolphin Manatee SeaTurtle Shark MantaRay
Eagle Owl Kingfisher Toucan Crane Flamingo Macaw Penguin
Frog Chameleon Spider StagBeetle Butterfly Dragonfly Seahorse Pufferfish'''.split()
ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / 'AnimalGuide/Assets.xcassets'
# Tight tile bounds, excluding the white gutters in the supplied sheet.
XS = [(20,169),(181,328),(337,482),(492,638),(648,794),(806,952),(963,1109),(1121,1267)]
YS = [(32,183),(198,345),(359,506),(521,664),(679,826)]

def export():
    sheet = Image.open(Path(__file__).with_name('reference.jpg')).convert('RGB')
    for i, name in enumerate(NAMES):
        x0,x1 = XS[i % 8]
        y0,y1 = YS[i // 8]
        # The sheet already masks every tile with rounded corners. Export a
        # centered square inside that mask: iOS must apply the only rounding.
        # A 16px inset clears the white corners and their JPEG antialiasing.
        side = min(x1 - x0, y1 - y0) - 32
        left = x0 + (x1 - x0 - side) // 2
        top = y0 + (y1 - y0 - side) // 2
        tile = sheet.crop((left, top, left + side, top + side))
        icon = tile.resize((1024,1024), Image.Resampling.LANCZOS)
        folder = ASSETS / ('AppIcon.appiconset' if name == 'Lion' else f'AppIcon-{name}.appiconset')
        folder.mkdir(exist_ok=True)
        icon.save(folder / f'{name}.png')
        (folder/'Contents.json').write_text(json.dumps({'images':[{'filename':f'{name}.png','idiom':'universal','platform':'ios','size':'1024x1024'}], 'info':{'author':'xcode','version':1}},indent=2)+'\n')
        preview = ASSETS / 'IconPreviews' / f'AppIconPreview-{name}.imageset'
        preview.mkdir(exist_ok=True)
        tile.resize((256,256), Image.Resampling.LANCZOS).save(preview/f'{name}.jpg', quality=95)
        (preview/'Contents.json').write_text(json.dumps({'images':[{'filename':f'{name}.jpg','idiom':'universal'}],'info':{'author':'xcode','version':1}},indent=2)+'\n')

if __name__ == '__main__':
    export()
