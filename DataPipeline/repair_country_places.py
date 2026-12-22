#!/usr/bin/env python3
"""Repair the countries that shared another region's iNaturalist place, in an existing catalog.

    python3 DataPipeline/repair_country_places.py AnimalGuide/Resources/AnimalGuide.sqlite \\
        AnimalGuide/Resources/AnimalRanges.sqlite
    python3 DataPipeline/repair_country_places.py AnimalGuide/Resources/PlantGuide.sqlite \\
        AnimalGuide/Resources/PlantRanges.sqlite
    python3 DataPipeline/domestic_taxa.py AnimalGuide/Resources/AnimalGuide.sqlite
    python3 DataPipeline/plant_native_status.py AnimalGuide/Resources/PlantGuide.sqlite

Until `build_database.resolve_shared_places()`, the place lookup gave small states and
disputed areas their neighbour's place: Vatican City and San Marino listed all ~10,000
animals observed in Italy with Italy's counts, Monaco France's, Macau China's, and the
Southern Patagonian Ice Field Argentina's; subregion and continent sums counted them twice
or three times. A full rebuild fixes that; this applies the same fix to the catalogs as they
are, without one.

For each affected country (the regions of the shared places, remembered in
`.cache/inat_country_places_repaired.json` for the next catalog) the species list becomes:
species whose range map covers at least 2 % of the country or 25,000 km² (build_database's
first two presence rules, on the current maps), plus species with at least
`--min-observations` verifiable observations in the country's own place, if it has one, with
those counts. Domestic animals are left to `domestic_taxa.py` (their cached counts for these
countries are dropped, so the next run fetches them again). Subregion and continent rows are
rebuilt from their countries, counts per region and taxon follow, and the endemism of species
whose countries changed is recomputed from their countries.

With `--recount` it instead re-fetches every country's observation counts past the API's
cap of 10,000 species per query (US, Australia, Brazil … for plants, two dozen countries for
animals had their list cut at the 10,000 most observed species, so rare species there had no
count and were missing where their range map did not list them), updates the counts and adds
the species observed at least `--min-observations` times. Run `plant_native_status.py` after
it on the plant catalog.
"""

import argparse
import json
import sqlite3
from collections import defaultdict
from pathlib import Path

import shapely

from build_database import (COUNTRIES_URL, KINGDOMS, download, fetch_country_places, fetch_place_species_counts,
                            km2, load_countries, log)
from clip_ranges import decode

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"
REPAIRED = CACHE / "inat_country_places_repaired.json"


def shared_regions(regions) -> set[str]:
    """Regions whose cached place is also another region's place."""
    places = json.loads((CACHE / "inat_country_places.json").read_text())
    by_place = defaultdict(list)
    for r in regions:
        if isinstance(places.get(r["id"]), int):
            by_place[places[r["id"]]].append(r["id"])
    return {rid for ids in by_place.values() if len(ids) > 1 for rid in ids}


def country_sets(db: sqlite3.Connection) -> dict[int, set[int]]:
    """{taxon id: keys of the countries it is listed in}."""
    result: dict[int, set[int]] = defaultdict(set)
    for tid, key in db.execute("SELECT rt.taxon_id, rt.region_key FROM region_taxon rt JOIN region r "
                               "ON r.key = rt.region_key WHERE r.kind = 'country'"):
        result[tid].add(key)
    return result


def rebuild_regions(db: sqlite3.Connection, old_countries: dict[int, set[int]]) -> int:
    """After country rows changed: subregion and continent rows again from their countries
    (observation counts summed; `introduced` is left NULL there, run griis.py or
    plant_native_status.py again), `taxon.region_count`, `region.taxon_count`, and the
    endemism of the taxa whose countries changed. Returns how many changed."""
    keys = dict(db.execute("SELECT id, key FROM region"))
    parent = dict(db.execute("SELECT key, parent_id FROM region"))
    catalog_taxa = {t for (t,) in db.execute("SELECT id FROM taxon")}
    # Subregions and continents from their countries.
    continent_key = {name: key for key, name in db.execute("SELECT key, continent FROM region WHERE kind = 'continent'")}
    ancestors = {key: (key, keys[parent[key]], continent_key[cont]) for key, cont in
                 db.execute("SELECT key, continent FROM region WHERE kind = 'country'")}
    # Like build_database: a country's subregion is its parent, its continent the one its own
    # continent field names (Mauritius and Seychelles: Eastern Africa, but Seven seas).
    countries_of = defaultdict(list)
    for key, levels in ancestors.items():
        for aggregate in levels[1:]:
            countries_of[aggregate].append(key)
    for aggregate, children in countries_of.items():
        db.execute("DELETE FROM region_taxon WHERE region_key = ?", (aggregate,))
        db.execute(f"""INSERT INTO region_taxon (region_key, taxon_id, observation_count) SELECT ?, taxon_id, sum(observation_count) FROM region_taxon
                       WHERE region_key IN ({','.join('?' * len(children))}) GROUP BY taxon_id""",
                   (aggregate, *children))
    db.execute("""UPDATE taxon SET region_count = (SELECT count(*) FROM region_taxon rt JOIN region r
                  ON r.key = rt.region_key WHERE r.kind = 'country' AND rt.taxon_id = taxon.id)""")
    db.execute("UPDATE region SET taxon_count = (SELECT count(*) FROM region_taxon rt WHERE rt.region_key = region.key)")

    # Endemism of the species whose countries changed: all their countries in one region.
    region_id = {key: rid for rid, key in keys.items()}
    new_countries = country_sets(db)
    changed = [tid for tid in catalog_taxa if old_countries.get(tid, set()) != new_countries.get(tid, set())]
    updates = []
    for tid in changed:
        countries = new_countries.get(tid, set())
        levels = []
        for level in range(3):
            ids = {ancestors[k][level] for k in countries}
            levels.append(region_id[ids.pop()] if len(ids) == 1 else None)
        current = db.execute("SELECT endemic_country, endemic_subregion, endemic_continent FROM taxon WHERE id = ?",
                             (tid,)).fetchone()
        # Keep an endemism from the range's area share where the countries still fit it.
        kept = []
        for level, (new, old) in enumerate(zip(levels, current)):
            if new is None and old is not None:
                ids = {ancestors[k][level] for k in countries}
                new = old if keys.get(old) in ids else None
            kept.append(new)
        updates.append((*kept, tid))
    db.executemany("UPDATE taxon SET endemic_country = ?, endemic_subregion = ?, endemic_continent = ? WHERE id = ?",
                   updates)
    return len(changed)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("ranges", type=Path)
    parser.add_argument("--min-observations", type=int, default=3)
    parser.add_argument("--min-country-share", type=float, default=0.02)
    parser.add_argument("--min-area-km2", type=float, default=25000)
    parser.add_argument("--recount", action="store_true",
                        help="instead: re-fetch every country's observation counts past the API's 10,000-species "
                             "cap, update the counts and add the species observed >= --min-observations times")
    args = parser.parse_args()

    regions, geoms = load_countries(download(COUNTRIES_URL, CACHE / "ne_10m_admin_0_countries.zip"), 0.01)
    if args.recount:
        places, affected = fetch_country_places(regions, CACHE), []
    else:
        remembered = set(json.loads(REPAIRED.read_text())) if REPAIRED.exists() else set()
        before = json.loads((CACHE / "inat_country_places.json").read_text())
        candidates = shared_regions(regions) | remembered
        places = fetch_country_places(regions, CACHE)   # resolves the shared places
        affected = sorted(rid for rid in candidates if before.get(rid) != places.get(rid) or rid in remembered)
        REPAIRED.write_text(json.dumps(sorted(remembered | set(affected))))
        log(f"Affected countries: {', '.join(f'{rid} (place {places.get(rid)})' for rid in affected)}")

    db = sqlite3.connect(args.catalog)
    kingdom = dict(db.execute("SELECT key, value FROM meta")).get("kingdom", "animals")
    keys = dict(db.execute("SELECT id, key FROM region"))
    columns = {row[1] for row in db.execute("PRAGMA table_info(taxon)")}
    domestic = {t for (t,) in db.execute("SELECT id FROM taxon WHERE domestic = 1")} if "domestic" in columns else set()
    catalog_taxa = {t for (t,) in db.execute("SELECT id FROM taxon")}

    ranges = sqlite3.connect(args.ranges)
    quantum = float(dict(ranges.execute("SELECT key, value FROM meta")).get("quantum", 0.02))
    index = {r["id"]: i for i, r in enumerate(regions)}
    old_countries = country_sets(db)

    for rid in affected:
        if rid not in keys or rid not in index:
            continue
        geom = geoms[index[rid]]
        area = km2([geom])[0]
        minx, miny, maxx, maxy = geom.bounds
        present: dict[int, int] = {}
        for tid, blob in ranges.execute(
                "SELECT taxon_id, shape FROM taxon_range WHERE max_lon >= ? AND min_lon <= ? AND max_lat >= ? "
                "AND min_lat <= ?", (minx, maxx, miny, maxy)):
            shape = decode(blob, quantum)
            if shape is None:
                continue
            shape = shapely.clip_by_rect(shape, minx, miny, maxx, maxy)
            if shape.is_empty or not shapely.intersects(shape, geom):
                continue
            overlap = km2([shapely.intersection(shape, geom)])[0]
            if overlap >= args.min_country_share * area or overlap >= args.min_area_km2:
                present[tid] = 0
        counts: dict[int, int] = {}
        if places.get(rid):
            for root in KINGDOMS[kingdom]["observation_taxa"]:
                counts.update(fetch_place_species_counts(places[rid], CACHE, root))
        for tid, n in counts.items():
            if tid in present or n >= args.min_observations:
                present[tid] = n
        rows = [(keys[rid], tid, n) for tid, n in present.items() if tid in catalog_taxa and tid not in domestic]
        old = db.execute("SELECT count(*) FROM region_taxon WHERE region_key = ?", (keys[rid],)).fetchone()[0]
        db.execute(f"DELETE FROM region_taxon WHERE region_key = ? AND taxon_id NOT IN "
                   f"(SELECT id FROM taxon WHERE {'domestic = 1' if domestic else '0'})", (keys[rid],))
        db.executemany("INSERT INTO region_taxon (region_key, taxon_id, observation_count) VALUES (?,?,?)", rows)
        log(f"  {rid}: {old:,} -> {len(rows):,} taxa (+ domestic)")

    if args.recount:
        for n, r in enumerate(regions, 1):
            rid = r["id"]
            if not places.get(rid) or rid not in keys:
                continue
            counts: dict[int, int] = {}
            for root in KINGDOMS[kingdom]["observation_taxa"]:
                counts.update(fetch_place_species_counts(places[rid], CACHE, root))
            current = dict(db.execute("SELECT taxon_id, observation_count FROM region_taxon WHERE region_key = ?",
                                      (keys[rid],)))
            updates = [(counts[tid], keys[rid], tid) for tid, old in current.items()
                       if tid in counts and counts[tid] != old and tid not in domestic]
            added = [(keys[rid], tid, c) for tid, c in counts.items() if tid not in current and tid in catalog_taxa
                     and tid not in domestic and c >= args.min_observations]
            db.executemany("UPDATE region_taxon SET observation_count = ? WHERE region_key = ? AND taxon_id = ?",
                           updates)
            db.executemany("INSERT INTO region_taxon (region_key, taxon_id, observation_count) VALUES (?,?,?)", added)
            if updates or added:
                log(f"  {rid}: {len(counts):,} species observed; {len(updates):,} counts updated, "
                    f"{len(added):,} species added")
            if n % 25 == 0:
                db.commit()
                log(f"  {n}/{len(regions)} countries")

    changed = rebuild_regions(db, old_countries)
    db.commit()
    db.execute("VACUUM")
    log(f"{changed:,} taxa changed countries; endemism recomputed for them")
    if domestic:
        counts_path = CACHE / "domestic_country_counts.json"
        if counts_path.exists():
            cached = json.loads(counts_path.read_text())
            for rid in affected:
                cached.pop(rid, None)
            counts_path.write_text(json.dumps(cached))
        log("Now run domestic_taxa.py on this catalog")


if __name__ == "__main__":
    main()
