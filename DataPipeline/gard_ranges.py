#!/usr/bin/env python3
"""Range maps for the reptiles the geomodel has none for, from GARD 1.7 (Global Assessment of
Reptile Distributions; expert range maps of all 10,914 land reptiles, CC0).

    python3 DataPipeline/gard_ranges.py AnimalGuide/Resources/AnimalGuide.sqlite \\
        AnimalGuide/Resources/AnimalRanges.sqlite
    python3 DataPipeline/griis.py AnimalGuide/Resources/AnimalGuide.sqlite      # introduced status again
    python3 DataPipeline/build_traits.py --biomes-only

The iNaturalist geomodel maps about 3,300 of the catalog's 7,000 reptiles; the others were in
the catalog only through observations, without a map. GARD (Roll et al. 2017, Caetano et al.
2022; Zenodo 6499637) is downloaded to `.cache/gard/`. A catalog reptile without a map whose
species name is a GARD `binomial` gets the GARD polygon, encoded like the clipped land ranges
(small islands kept). Its countries are added like build_database's presence rule (the range
covers 2 % of the country or 25,000 km², or the country holds 25 % of the range), next to the
countries where it was observed; subregions, continents and endemism (all countries in one
region, or ≥ 95 % of the range there) follow. A map that misses the countries of 70 % of the
species' observations (as `check_ranges.py`; a species split differently) is skipped. Run it
after `check_ranges.py`.
"""

import argparse
import sqlite3
import urllib.request
from collections import defaultdict
from pathlib import Path

import pyogrio
import shapely

from build_database import COUNTRIES_URL, download, encode_range, km2, load_countries, log, slug
from repair_country_places import country_sets, rebuild_regions

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "gard"
FILES = ["Gard_1_7_ranges.shp", "Gard_1_7_ranges.shx", "Gard_1_7_ranges.dbf", "Gard_1_7_ranges.prj"]
URL = "https://zenodo.org/records/6499637/files/{}?download=1"
MAX_TOLERANCE = 0.75 * 20 / 111.32   # as the clipped land ranges (clip_ranges.py)


def fetch() -> Path:
    CACHE.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        path = CACHE / name
        if not path.exists():
            log(f"Downloading {name}")
            with urllib.request.urlopen(URL.format(name), timeout=600) as resp, path.with_suffix(".part").open("wb") as out:
                while chunk := resp.read(1 << 20):
                    out.write(chunk)
            path.with_suffix(".part").rename(path)
    return CACHE / FILES[0]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("ranges", type=Path)
    parser.add_argument("--min-country-share", type=float, default=0.02)
    parser.add_argument("--min-area-km2", type=float, default=25000)
    parser.add_argument("--min-range-share", type=float, default=0.25)
    parser.add_argument("--endemic-share", type=float, default=0.95)
    args = parser.parse_args()

    db = sqlite3.connect(args.catalog)
    ranges = sqlite3.connect(args.ranges)
    mapped = {t for (t,) in ranges.execute("SELECT taxon_id FROM taxon_range")}
    missing = {name: tid for tid, name in db.execute(
        "SELECT id, scientific_name FROM taxon WHERE iconic_group = 'Reptilia' AND rank = 'species'")
        if tid not in mapped}
    log(f"{len(missing):,} catalog reptiles without a range map")

    gard = pyogrio.read_dataframe(fetch(), columns=["binomial"])
    gard = gard[gard["binomial"].isin(missing)]
    log(f"{len(gard):,} of them in GARD")

    regions, geoms = load_countries(download(COUNTRIES_URL, HERE / ".cache" / "ne_10m_admin_0_countries.zip"), 0.01)
    tree = shapely.STRtree(geoms)
    country_area = km2(geoms)
    key_of = dict(db.execute("SELECT id, key FROM region"))
    region_rows = {r["id"]: r for r in regions}
    old_countries = country_sets(db)
    # Observations per country, to skip GARD maps of a differently split species (the map
    # misses where iNaturalist observations of that name are), as check_ranges.py does.
    index = {r["id"]: i for i, r in enumerate(regions)}
    observed: dict[int, list[tuple[int, int]]] = defaultdict(list)
    for tid, rid, n in db.execute("""SELECT rt.taxon_id, r.id, rt.observation_count FROM region_taxon rt
                                     JOIN region r ON r.key = rt.region_key
                                     WHERE r.kind = 'country' AND rt.observation_count > 0"""):
        if rid in index:
            observed[tid].append((index[rid], n))
    skipped = []
    new_rows, new_maps, area_endemic = [], [], {}
    for name, geom in zip(gard["binomial"], gard.geometry):
        tid = missing[name]
        geom = shapely.make_valid(geom)
        encoded = None
        for attempt in (lambda: encode_range(geom, keep_islands=True, max_tolerance=MAX_TOLERANCE),
                        lambda: encode_range(shapely.buffer(geom, 0), keep_islands=True, max_tolerance=MAX_TOLERANCE),
                        lambda: encode_range(shapely.buffer(geom, 0), max_tolerance=MAX_TOLERANCE)):
            try:
                encoded = attempt()
                break
            except shapely.errors.GEOSException:
                continue
        if not encoded:
            log(f"  {name}: polygon could not be encoded")
            continue
        counts = observed.get(tid, [])
        total_observed = sum(n for _, n in counts)
        if total_observed >= 20:
            near = set(tree.query(geom, predicate="dwithin", distance=1.5).tolist())
            if sum(n for i, n in counts if i in near) < 0.3 * total_observed:
                skipped.append(name)
                continue
        (min_lon, min_lat, max_lon, max_lat), blob = encoded
        new_maps.append((tid, min_lon, min_lat, max_lon, max_lat, blob))
        hits = tree.query(geom, predicate="intersects")
        if not len(hits):
            continue
        overlaps = km2([shapely.intersection(geom, geoms[i]) for i in hits])
        total = overlaps.sum()
        land: dict[str, float] = {}
        for i, overlap in zip(hits, overlaps):
            rid = regions[i]["id"]
            if rid not in key_of:
                continue
            if (overlap >= args.min_country_share * country_area[i] or overlap >= args.min_area_km2
                    or (total > 0 and overlap >= args.min_range_share * total)):
                new_rows.append((key_of[rid], tid, 0))
            land[rid] = land.get(rid, 0) + float(overlap)
        if total > 0:
            area_endemic[tid] = land
    ranges.executemany("INSERT OR REPLACE INTO taxon_range VALUES (?,?,?,?,?,?)", new_maps)
    # Maps not from the geomodel, so the app credits their source (NULL/absent: iNaturalist).
    ranges.execute("CREATE TABLE IF NOT EXISTS range_source (taxon_id INTEGER PRIMARY KEY, source TEXT NOT NULL)")
    ranges.executemany("INSERT OR REPLACE INTO range_source VALUES (?, 'gard')", [(m[0],) for m in new_maps])
    ranges.commit()
    ranges.execute("VACUUM")
    db.executemany("INSERT OR IGNORE INTO region_taxon (region_key, taxon_id, observation_count) VALUES (?,?,?)",
                   new_rows)
    changed = rebuild_regions(db, old_countries)

    # Endemism from the range's area, as build_database: a region holding ≥ 95 % of the range.
    updates = []
    for tid, land in area_endemic.items():
        total = sum(land.values())
        current = list(db.execute("SELECT endemic_country, endemic_subregion, endemic_continent FROM taxon "
                                  "WHERE id = ?", (tid,)).fetchone())
        for level, field in enumerate(("id", "subregion", "continent")):
            if current[level] is not None:
                continue
            shares: dict[str, float] = defaultdict(float)
            for rid, area in land.items():
                r = region_rows[rid]
                shares[(rid, f"subregion:{slug(r['subregion'] or '')}", f"continent:{slug(r['continent'] or '')}")[level]] += area
            best, best_area = max(shares.items(), key=lambda kv: kv[1])
            if best_area / total >= args.endemic_share and best in key_of:
                current[level] = best
        updates.append((*current, tid))
    db.executemany("UPDATE taxon SET endemic_country = ?, endemic_subregion = ?, endemic_continent = ? WHERE id = ?",
                   updates)
    db.commit()
    db.execute("VACUUM")
    log(f"Skipped {len(skipped)} maps that miss where the species is observed: {', '.join(skipped)}")
    log(f"{len(new_maps):,} GARD maps added; {len(new_rows):,} country rows; {changed:,} taxa changed countries")


if __name__ == "__main__":
    main()
