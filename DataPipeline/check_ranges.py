#!/usr/bin/env python3
"""Drop range maps that miss most of where a species is actually observed.

    python3 DataPipeline/check_ranges.py AnimalGuide/Resources/AnimalGuide.sqlite \\
        AnimalGuide/Resources/AnimalRanges.sqlite [--dry-run]
    python3 DataPipeline/check_ranges.py AnimalGuide/Resources/PlantGuide.sqlite \\
        AnimalGuide/Resources/PlantRanges.sqlite [--dry-run]

Some geomodel maps lost their main piece upstream: Common Sandpiper's 2.36 map is a few
coastal patches with no Europe, Siberia or Africa, bay laurel's has no Mediterranean.
Older geomodel versions have the same holes, and the complete maps iNaturalist shows on
its taxon pages are attachments uploaded by its users (often from BirdLife or IUCN) with no
licence of their own, so they can't replace them. A wrong map is worse than none: the
app shows the species' country list where it has no map.

A map is dropped when the countries it reaches (within `--buffer` degrees, 1.5° by default:
Natural Earth draws Crimea in Russia, iNaturalist counts it in Ukraine) hold less than
`--min-coverage` of the species' iNaturalist observations, counted per country in
`region_taxon`, for species with at least `--min-observations` of them. Run it after the
range steps (clip_ranges.py, antarctica_taxa.py --ranges) and before
`build_traits.py --biomes-only`.
"""

import argparse
import multiprocessing
import sqlite3
from pathlib import Path

import shapely

from build_database import COUNTRIES_URL, download, load_countries, log
from clip_ranges import decode

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"

TREE = None
QUANTUM = None
BUFFER = None


def coverage(args):
    tid, blob, counts = args
    shape = decode(blob, QUANTUM)
    if shape is None:
        return tid, None
    near = set(TREE.query(shape, predicate="dwithin", distance=BUFFER).tolist())
    total = sum(n for _, n in counts)
    return tid, sum(n for i, n in counts if i in near) / total


def main() -> None:
    global TREE, QUANTUM, BUFFER
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("ranges", type=Path)
    parser.add_argument("--min-coverage", type=float, default=0.3)
    parser.add_argument("--min-observations", type=int, default=20)
    parser.add_argument("--buffer", type=float, default=1.5, help="degrees around the map (Crimea: drawn in Russia, observed in Ukraine)")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    regions, geoms = load_countries(download(COUNTRIES_URL, CACHE / "ne_10m_admin_0_countries.zip"), 0.01)
    index = {r["id"]: i for i, r in enumerate(regions)}
    TREE, BUFFER = shapely.STRtree(geoms), args.buffer
    db = sqlite3.connect(args.catalog)
    counts: dict[int, list] = {}
    for tid, rid, n in db.execute("""SELECT rt.taxon_id, r.id, rt.observation_count FROM region_taxon rt
                                     JOIN region r ON r.key = rt.region_key
                                     WHERE r.kind = 'country' AND rt.observation_count > 0"""):
        if rid in index:
            counts.setdefault(tid, []).append((index[rid], n))
    names = dict(db.execute("SELECT id, coalesce(common_name, scientific_name) FROM taxon"))

    ranges = sqlite3.connect(args.ranges)
    QUANTUM = float(dict(ranges.execute("SELECT key, value FROM meta")).get("quantum", 0.02))
    rows = [(tid, blob, counts[tid]) for tid, blob in ranges.execute("SELECT taxon_id, shape FROM taxon_range")
            if sum(n for _, n in counts.get(tid, [])) >= args.min_observations]
    log(f"Checking {len(rows):,} maps of species with >= {args.min_observations} observations")
    with multiprocessing.get_context("fork").Pool() as pool:
        results = pool.map(coverage, rows, chunksize=64)
    bad = sorted((cov, tid) for tid, cov in results if cov is not None and cov < args.min_coverage)
    for cov, tid in bad:
        total = sum(n for _, n in counts[tid])
        log(f"  {names.get(tid, tid)} ({tid}): {cov:.0%} of {total:,} observations inside the map")
    log(f"{len(bad)} maps reach countries with < {args.min_coverage:.0%} of the observations")
    if args.dry_run or not bad:
        return
    ranges.executemany("DELETE FROM taxon_range WHERE taxon_id = ?", [(tid,) for _, tid in bad])
    if ranges.execute("SELECT 1 FROM sqlite_master WHERE name = 'range_source'").fetchone():
        ranges.executemany("DELETE FROM range_source WHERE taxon_id = ?", [(tid,) for _, tid in bad])
    ranges.commit()
    ranges.execute("VACUUM")
    # Their biomes were measured on the broken maps; build_traits.py --biomes-only keeps the
    # biomes of species without a map, so clear them here.
    if db.execute("SELECT 1 FROM sqlite_master WHERE name = 'taxon_trait'").fetchone():
        db.executemany("UPDATE taxon_trait SET biomes = NULL WHERE taxon_id = ?", [(tid,) for _, tid in bad])
        db.commit()
    log(f"Dropped {len(bad)} maps; now run build_traits.py --biomes-only")


if __name__ == "__main__":
    main()
