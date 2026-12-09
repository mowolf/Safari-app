#!/usr/bin/env python3
"""Biomes of animals that never leave the water.

`build_traits.py` measures biomes by laying an animal's range map over the RESOLVE
ecoregions. For animals that live only in water that measures the wrong thing:

- A marine range drawn along a coast reaches over the shore, so a reef fish got
  "Sea 93 %, Tropical forest 6 %".
- A freshwater range covers the catchment of its rivers and lakes, so its biomes say
  which land the water runs through ("Tropical forest 80 %"), not where the fish lives.

This step keeps only the water biomes (sea and mangroves) of marine ranges, scaled back to
100 %, and removes the biomes of freshwater ones (their habitat data says fresh water).
It runs at the end of `build_traits.py` and can be applied to an existing catalog:

  python3 DataPipeline/aquatic_biomes.py AnimalGuide/Resources/AnimalGuide.sqlite
"""

from __future__ import annotations

import argparse
import sqlite3
from collections import Counter
from pathlib import Path

# Fish without lifestyle data are still fully aquatic.
FISH_CLASSES = {"Actinopterygii", "Chondrichthyes", "Elasmobranchii", "Holocephali", "Myxini",
                "Petromyzonti", "Sarcopterygii"}
# Water birds, turtles, crocodiles, frogs and aquatic insects nest, bask or fly over land:
# the land biomes of their ranges are where they are met.
LEAVES_WATER = {"Aves", "Reptilia", "Amphibia", "Insecta", "Arachnida"}
WATER_BIOMES = ("sea", "mangroves")
MIN_SHARE = 3  # as in build_traits._biome_shares


def is_fully_aquatic(group: str | None, class_name: str | None, lifestyle: str | None) -> bool:
    if group in LEAVES_WATER:
        return False
    if lifestyle:
        return lifestyle == "water"
    return group == "Actinopterygii" or class_name in FISH_CLASSES


def water_biomes(text: str) -> str | None:
    """`sea:93,tropical_forest:6` → `sea:100`; None for a range mostly on land."""
    shares = {}
    for part in text.split(","):
        name, _, value = part.partition(":")
        shares[name] = int(value)
    if shares.get("sea", 0) < 50:
        return None
    kept = {k: v for k, v in shares.items() if k in WATER_BIOMES}
    total = sum(kept.values())
    scaled = {k: round(100 * v / total) for k, v in kept.items()}
    scaled = {k: v for k, v in sorted(scaled.items(), key=lambda kv: -kv[1]) if v >= MIN_SHARE}
    return ",".join(f"{k}:{v}" for k, v in scaled.items())


def apply_aquatic_biomes(connection: sqlite3.Connection) -> Counter:
    counts: Counter = Counter()
    rows = connection.execute(
        "SELECT tt.taxon_id, t.iconic_group, t.class, tt.lifestyle, tt.biomes "
        "FROM taxon_trait tt JOIN taxon t ON t.id = tt.taxon_id WHERE tt.biomes IS NOT NULL").fetchall()
    updates = []
    for taxon_id, group, class_name, lifestyle, biomes in rows:
        if not is_fully_aquatic(group, class_name, lifestyle):
            continue
        cleaned = water_biomes(biomes)
        if cleaned == biomes:
            continue
        counts["marine, land removed" if cleaned else "freshwater, removed"] += 1
        updates.append((cleaned, taxon_id))
    connection.executemany("UPDATE taxon_trait SET biomes = ? WHERE taxon_id = ?", updates)
    return counts


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    args = parser.parse_args()
    with sqlite3.connect(args.database.resolve().as_uri() + "?mode=rw", uri=True) as connection:
        print(dict(apply_aquatic_biomes(connection)))


if __name__ == "__main__":
    main()
