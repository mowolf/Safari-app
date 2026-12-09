#!/usr/bin/env python3
"""Biomes of animals that never leave the water.

`build_traits.py` measures biomes by laying an animal's range map over the RESOLVE
ecoregions. For animals that live only in water that measures the wrong thing:

- A marine range drawn along a coast reaches over the shore, so a reef fish got
  "Sea 93 %, Tropical forest 6 %".
- A freshwater range covers the land its rivers and lakes run through, so its biomes said
  "Tropical forest 80 %" instead of where the fish lives.

Freshwater-only animals whose map lies mostly at sea lose the map (it is wrong; see
`drop_sea_maps`). Then this step keeps only the water biomes (sea and mangroves) of marine ranges, scaled back to
100 %, and gives freshwater ranges the waters the animal lives in: `river` and/or `lake`
from FishBase (its Stream and Lakes flags), else `freshwater` (rivers and lakes). Those are
not measured shares: they are split evenly and the app shows them without a percentage.

It runs at the end of `build_traits.py` and can be applied to an existing catalog:

  python3 DataPipeline/aquatic_biomes.py AnimalGuide/Resources/AnimalGuide.sqlite
"""

from __future__ import annotations

import argparse
import csv
import gzip
import sqlite3
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "traits"
FISHBASE_SPECIES = CACHE / "fishbase_v25.04_species.parquet"
FISHBASE_ECOLOGY = CACHE / "fishbase_v25.04_ecology.parquet"
LINKS = HERE / "taxon_links.csv.gz"

# Fish without lifestyle data are still fully aquatic.
FISH_CLASSES = {"Actinopterygii", "Chondrichthyes", "Elasmobranchii", "Holocephali", "Myxini",
                "Petromyzonti", "Sarcopterygii"}
# Water birds, turtles, crocodiles, frogs and aquatic insects nest, bask or fly over land:
# the land biomes of their ranges are where they are met.
LEAVES_WATER = {"Aves", "Reptilia", "Amphibia", "Insecta", "Arachnida"}
SEA_BIOMES = ("sea", "mangroves")
FRESHWATER_BIOMES = ("river", "lake")
MIN_SHARE = 3  # as in build_traits._biome_shares


def is_fully_aquatic(group: str | None, class_name: str | None, lifestyle: str | None) -> bool:
    if group in LEAVES_WATER:
        return False
    if lifestyle:
        return lifestyle == "water"
    return group == "Actinopterygii" or class_name in FISH_CLASSES


def fishbase_waters(connection: sqlite3.Connection, species: Path = FISHBASE_SPECIES,
                    ecology: Path = FISHBASE_ECOLOGY, links: Path = LINKS) -> dict[int, list[str]]:
    """Taxon id → `river` and/or `lake` from FishBase; empty when the files are missing."""
    if not species.exists() or not ecology.exists():
        print(f"  no FishBase files in {species.parent}: freshwater fish get 'freshwater'")
        return {}
    import pandas as pd
    by_code: dict[str, int] = {}
    if links.exists():
        with gzip.open(links, "rt", encoding="utf-8") as f:
            for row in csv.DictReader(f):
                if row.get("fishbase"):
                    by_code.setdefault(row["fishbase"], int(row["taxon_id"]))
    by_name = {name: tid for tid, name in connection.execute("SELECT id, scientific_name FROM taxon")}
    for row in pd.read_parquet(species, columns=["SpecCode", "Genus", "Species"]).dropna().to_dict("records"):
        tid = by_name.get(f"{row['Genus']} {row['Species']}")
        if tid:
            by_code.setdefault(str(int(row["SpecCode"])), tid)
    waters: dict[int, list[str]] = {}
    eco = pd.read_parquet(ecology, columns=["SpecCode", "Stream", "Lakes"]).dropna(subset=["SpecCode"])
    eco = eco.drop_duplicates("SpecCode")
    for row in eco.to_dict("records"):
        tid = by_code.get(str(int(row["SpecCode"])))
        kinds = [kind for column, kind in (("Stream", "river"), ("Lakes", "lake")) if row[column] in (1, -1)]
        if tid and kinds:
            waters[tid] = kinds
    return waters


def parse(text: str) -> dict[str, int]:
    shares = {}
    for part in text.split(","):
        name, _, value = part.partition(":")
        shares[name] = int(value)
    return shares


def lives_in_fresh_water(shares: dict[str, int], habitats: str | None) -> bool:
    """The habitat data decides (a carp's range map is mostly sea); fish of both fresh and
    salt water, and animals without habitat data, go by how much of the range is sea."""
    habitats = set((habitats or "").split(","))
    fresh, marine = "freshwater" in habitats, bool(habitats & {"sea", "reef"})
    if fresh != marine:
        return fresh
    return shares.get("sea", 0) < 50


def water_biomes(text: str, waters: list[str] | None, habitats: str | None = None) -> str:
    """`sea:93,tropical_forest:6` → `sea:100`; a freshwater fish → `river:50,lake:50`."""
    shares = parse(text)
    if lives_in_fresh_water(shares, habitats):
        # Already converted (a second run without the FishBase files) keeps its waters.
        kinds = waters or [k for k in FRESHWATER_BIOMES if k in shares] or ["freshwater"]
        return ",".join(f"{kind}:{round(100 / len(kinds))}" for kind in kinds)
    kept = {k: v for k, v in shares.items() if k in SEA_BIOMES} or {"sea": 100}
    total = sum(kept.values())
    scaled = {k: round(100 * v / total) for k, v in kept.items()}
    scaled = {k: v for k, v in sorted(scaled.items(), key=lambda kv: -kv[1]) if v >= MIN_SHARE}
    return ",".join(f"{k}:{v}" for k, v in scaled.items())


def freshwater_only(habitats: str | None) -> bool:
    habitats = set((habitats or "").split(","))
    return "freshwater" in habitats and not habitats & {"sea", "reef"}


def drop_sea_maps(connection: sqlite3.Connection, ranges: sqlite3.Connection | None) -> list[int]:
    """Removes the range maps of freshwater-only animals that lie mostly at sea.

    iNaturalist's geomodel sometimes gets these badly wrong: the common carp's map (2.36) is
    96 % open Pacific around introduced island populations and misses Europe, Asia and North
    America. Without a map the app treats the animal like others without one (the finder
    keeps it as a possible match). Uses the measured biomes, so it runs before they are
    converted; converted ones have no sea share, so a second run removes nothing."""
    dropped = []
    rows = connection.execute(
        "SELECT tt.taxon_id, t.iconic_group, t.class, tt.lifestyle, tt.habitats, tt.biomes "
        "FROM taxon_trait tt JOIN taxon t ON t.id = tt.taxon_id WHERE tt.biomes IS NOT NULL").fetchall()
    for taxon_id, group, class_name, lifestyle, habitats, biomes in rows:
        if (is_fully_aquatic(group, class_name, lifestyle) and freshwater_only(habitats)
                and parse(biomes).get("sea", 0) >= 50):
            dropped.append(taxon_id)
    if ranges is not None and dropped:
        ranges.executemany("DELETE FROM taxon_range WHERE taxon_id = ?", [(tid,) for tid in dropped])
        ranges.commit()
    return dropped


def apply_aquatic_biomes(connection: sqlite3.Connection, waters: dict[int, list[str]] | None = None,
                         ranges: sqlite3.Connection | None = None) -> Counter:
    waters = fishbase_waters(connection) if waters is None else waters
    counts: Counter = Counter()
    dropped = drop_sea_maps(connection, ranges)
    if dropped:
        counts["range map dropped"] = len(dropped)
    rows = connection.execute(
        "SELECT tt.taxon_id, t.iconic_group, t.class, tt.lifestyle, tt.habitats, tt.biomes "
        "FROM taxon_trait tt JOIN taxon t ON t.id = tt.taxon_id WHERE tt.biomes IS NOT NULL").fetchall()
    updates = []
    for taxon_id, group, class_name, lifestyle, habitats, biomes in rows:
        if not is_fully_aquatic(group, class_name, lifestyle):
            continue
        cleaned = water_biomes(biomes, waters.get(taxon_id), habitats)
        if cleaned == biomes:
            continue
        counts["sea" if "sea" in cleaned or "mangroves" in cleaned else cleaned.split(":")[0]
               if "," not in cleaned else "river and lake"] += 1
        updates.append((cleaned, taxon_id))
    connection.executemany("UPDATE taxon_trait SET biomes = ? WHERE taxon_id = ?", updates)
    return counts


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--ranges", type=Path, help="AnimalRanges.sqlite (default: next to the catalog)")
    args = parser.parse_args()
    ranges_path = args.ranges or args.database.with_name("AnimalRanges.sqlite")
    ranges = sqlite3.connect(ranges_path.resolve().as_uri() + "?mode=rw", uri=True) if ranges_path.exists() else None
    with sqlite3.connect(args.database.resolve().as_uri() + "?mode=rw", uri=True) as connection:
        print(dict(apply_aquatic_biomes(connection, ranges=ranges)))
    if ranges is not None:
        ranges.execute("VACUUM")
        ranges.close()


if __name__ == "__main__":
    main()
