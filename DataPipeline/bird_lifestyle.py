#!/usr/bin/env python3
"""Where a bird is seen, not only where it feeds.

`build_traits.py` takes birds' lifestyles from EltonTraits' foraging strata (where a bird
finds its food), which replaced AVONET's primary lifestyle. That made eagles, buzzards,
kites, kestrels and owls "on the ground": they catch their prey there, but they are seen
perched in trees or soaring. This step puts AVONET's primary lifestyle (Insessorial →
trees, Aerial → air, Terrestrial → ground, Aquatic → water; none for Generalist) first and
keeps the foraging strata after it (at most three). Long-crested Eagle: ground → trees,
ground. Common Kestrel: ground → air, ground.

It runs at the end of `build_traits.py` and can be applied to an existing catalog:

  python3 DataPipeline/bird_lifestyle.py AnimalGuide/Resources/AnimalGuide.sqlite
"""

from __future__ import annotations

import argparse
import io
import sqlite3
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
AVONET = HERE / ".cache" / "traits" / "AVONET_ELEData.zip"
LIFESTYLE = {"Aerial": "air", "Terrestrial": "ground", "Insessorial": "trees", "Aquatic": "water"}
# eBird/Clements first: closest to iNaturalist (as in build_traits.load_avonet).
SHEETS = [("ELEData/TraitData/AVONET2_eBird.xlsx", "AVONET2_eBird", "Species2"),
          ("ELEData/TraitData/AVONET1_Birdlife.xlsx", "AVONET1_BirdLife", "Species1"),
          ("ELEData/TraitData/AVONET3_BirdTree.xlsx", "AVONET3_BirdTree", "Species3")]


def primary_lifestyles(path: Path = AVONET) -> dict[str, str]:
    """Scientific name → lifestyle code; empty when the AVONET archive is missing."""
    if not path.exists():
        print(f"  no {path.name}: bird lifestyles left as they are")
        return {}
    import pandas as pd
    result: dict[str, str] = {}
    with zipfile.ZipFile(path) as z:
        for member, sheet, column in SHEETS:
            df = pd.read_excel(io.BytesIO(z.read(member)), sheet_name=sheet, usecols=[column, "Primary.Lifestyle"])
            for name, lifestyle in zip(df[column], df["Primary.Lifestyle"]):
                if isinstance(name, str) and lifestyle in LIFESTYLE:
                    result.setdefault(name, LIFESTYLE[lifestyle])
    return result


def apply_bird_lifestyle(connection: sqlite3.Connection, primary: dict[str, str] | None = None) -> int:
    primary = primary_lifestyles() if primary is None else primary
    updates = []
    for taxon_id, name, lifestyle in connection.execute(
            "SELECT t.id, t.scientific_name, tt.lifestyle FROM taxon t JOIN taxon_trait tt ON tt.taxon_id = t.id "
            "WHERE t.iconic_group = 'Aves'"):
        first = primary.get(name)
        if not first:
            continue
        current = lifestyle.split(",") if lifestyle else []
        merged = ",".join(([first] + [code for code in current if code != first])[:3])
        if merged != lifestyle:
            updates.append((merged, taxon_id))
    connection.executemany("UPDATE taxon_trait SET lifestyle = ? WHERE taxon_id = ?", updates)
    return len(updates)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    args = parser.parse_args()
    with sqlite3.connect(args.database.resolve().as_uri() + "?mode=rw", uri=True) as connection:
        print(f"Changed the lifestyle of {apply_bird_lifestyle(connection):,} birds")


if __name__ == "__main__":
    main()
