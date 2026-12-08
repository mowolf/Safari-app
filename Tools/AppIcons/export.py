"""Export complete generated square artwork to iOS assets. Requires Pillow.

No cropping, padding, borders or rounding: iOS owns the corner mask.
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
# Every source is a standalone square image. Never crop to remove a border:
# regenerate bad source artwork instead, preserving the animal's composition.

def export():
    for name in NAMES:
        tile = Image.open(Path(__file__).with_name('Artwork') / f'{name}.png').convert('RGB')
        if tile.width != tile.height or tile.width < 1024:
            raise ValueError(f'{name}: expected square artwork at least 1024px')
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
