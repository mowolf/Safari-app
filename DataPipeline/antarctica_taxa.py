#!/usr/bin/env python3
"""Decide which species live in Antarctica from iNaturalist observations south of 60° S.

    python3 DataPipeline/antarctica_taxa.py AnimalGuide/Resources/AnimalGuide.sqlite
    python3 DataPipeline/antarctica_taxa.py AnimalGuide/Resources/PlantGuide.sqlite

The per-country observation step of `build_database.py` finds each country's iNaturalist
place, and Antarctica has none, so the country AQ only got species from range maps. Those
put Arctic species there: maps that wrap around the globe were stored closed through a pole,
and some unclipped shapes (seabirds, seals) still reach the far south. That listed puffins,
loons, eiders, walrus and house flies in Antarctica, while Cape petrels and wandering
albatrosses were missing.

This step counts verifiable observations per species south of 60° S (the Antarctic Treaty
area; `/v1/observations/species_counts` with a bounding box, below Animalia or Plantae and
Fungi) and makes the Antarctica rows of `region_taxon` (country AQ, its subregion and
continent) exactly the species with at least `--min-observations` (default 3, as for the
other countries) there, with those counts as `observation_count`. Region and country counts
follow. A species added this way loses an endemism to another region, since it now also
lives in Antarctica.

With `--ranges`, the range maps follow the list: every map of a species that does not live
in Antarctica loses what lies south of 60° S. The geomodel predicts the Antarctic coast for
many Arctic seabirds, seals and waterfowl while losing most of their Arctic range (in 2.34,
2.35 and 2.36 alike), so the Northern Fulmar, Ivory Gull or Harp Seal were drawn mostly in
Antarctica. The model mirrors the other way too (Adelie Penguin, Cape Petrel, Antarctic hair
grass and New Zealand plants reached the Arctic), so species with at least 90 % of their
observations in southern-hemisphere countries lose what lies north of 60° N. When what is left no longer reaches (within 50 km) the countries of at least
`--min-coverage` (30 %) of the species' observations, the map is dropped and the app shows
the country list instead, as for every species without a range map.

Run after `build_database.py` (and `domestic_taxa.py`, `update_ranges.py`, `clip_ranges.py`),
then `build_traits.py --biomes-only`. Answers are cached in
`.cache/inat_antarctica_<taxon id>.json` (`--refresh` asks again).

    python3 antarctica_taxa.py ../AnimalGuide/Resources/AnimalGuide.sqlite \
        --ranges ../AnimalGuide/Resources/AnimalRanges.sqlite
    python3 antarctica_taxa.py ../AnimalGuide/Resources/PlantGuide.sqlite \
        --ranges ../AnimalGuide/Resources/PlantRanges.sqlite
"""

import argparse
import json
from collections import Counter
import sqlite3
import time
import urllib.parse
import urllib.request
from pathlib import Path

import shapely

from build_database import COUNTRIES_URL, download, encode_range, load_countries
from build_links import USER_AGENT, log
from clip_ranges import decode

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"
API = "https://api.inaturalist.org/v1/observations/species_counts"
ROOTS = {"animals": [1], "plants": [47126, 47170]}   # Animalia; Plantae, Fungi
AQ = ("country:AQ", "subregion:antarctica", "continent:antarctica")
FAR_SOUTH = shapely.box(-180, -90, 180, -60)
FAR_NORTH = shapely.box(-180, 60, 180, 90)
# Species with this share of their observations in southern-hemisphere countries lose the far north.
SOUTHERN_SHARE = 0.9
# Re-encoding keeps islands and simplifies by at most this (as clip_ranges.py does).
MAX_TOLERANCE = 0.75 * 20 / 111.32


def species_counts(root: int, refresh: bool) -> dict[int, int]:
    path = CACHE / f"inat_antarctica_{root}.json"
    if path.exists() and not refresh:
        return {int(k): v for k, v in json.loads(path.read_text()).items()}
    counts: dict[int, int] = {}
    page = 1
    while True:
        params = dict(verifiable="true", swlat=-90, swlng=-180, nelat=-60, nelng=180, taxon_id=root,
                      per_page=500, page=page)
        request = urllib.request.Request(f"{API}?{urllib.parse.urlencode(params)}", headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(request, timeout=60) as response:
            data = json.load(response)
        counts.update({row["taxon"]["id"]: row["count"] for row in data["results"]})
        if page * 500 >= data["total_results"]:
            break
        page += 1
        time.sleep(1.1)
    CACHE.mkdir(exist_ok=True)
    path.write_text(json.dumps(counts))
    return counts


def cut_polar_mirrors(db: sqlite3.Connection, ranges_path: Path, antarctic: set[int], min_coverage: float,
                      names: dict[int, str]) -> None:
    """Takes the far south off the maps of species that don't live in Antarctica, and the far
    north off the maps of southern species (see the module docstring)."""
    regions, geoms = load_countries(download(COUNTRIES_URL, CACHE / "ne_10m_admin_0_countries.zip"), 0.01)
    index = {r["id"]: i for i, r in enumerate(regions)}
    southern = {index[r["id"]] for r in regions if shapely.centroid(geoms[index[r["id"]]]).y < 0}
    tree = shapely.STRtree(geoms)
    observations: dict[int, list[tuple[int, int]]] = {}
    for tid, region_id, n in db.execute("""SELECT rt.taxon_id, r.id, rt.observation_count FROM region_taxon rt
            JOIN region r ON r.key = rt.region_key WHERE r.kind = 'country'"""):
        if region_id in index:
            observations.setdefault(tid, []).append((index[region_id], n or 0))

    ranges = sqlite3.connect(ranges_path)
    quantum = float(dict(ranges.execute("SELECT key, value FROM meta")).get("quantum", 0.02))
    updates, dropped, cut = [], [], Counter()
    for tid, blob in ranges.execute(
            "SELECT taxon_id, shape FROM taxon_range WHERE min_lat < -60 OR max_lat > 60").fetchall():
        counts = observations.get(tid, [])
        total = sum(n for _, n in counts)
        mostly_south = total > 0 and sum(n for i, n in counts if i in southern) >= SOUTHERN_SHARE * total
        geom = decode(blob, quantum)
        if geom is None:
            continue
        rest = geom
        for zone, applies, label in ((FAR_SOUTH, tid not in antarctic, "south"), (FAR_NORTH, mostly_south, "north")):
            if applies and shapely.area(shapely.intersection(rest, zone)) > 0:
                rest = shapely.make_valid(shapely.difference(rest, zone))
                cut[label] += 1
        if rest is geom:
            continue
        encoded = None if rest.is_empty else encode_range(rest, keep_islands=True, max_tolerance=MAX_TOLERANCE)
        if encoded and total:
            near = set(tree.query(shapely.buffer(rest, 0.5), predicate="intersects").tolist())
            if sum(n for i, n in counts if i in near) < min_coverage * total:
                encoded = None
        if encoded:
            updates.append((*encoded[0], encoded[1], tid))
        else:
            dropped.append(tid)
    ranges.executemany("UPDATE taxon_range SET min_lon = ?, min_lat = ?, max_lon = ?, max_lat = ?, shape = ? "
                       "WHERE taxon_id = ?", updates)
    ranges.executemany("DELETE FROM taxon_range WHERE taxon_id = ?", [(t,) for t in dropped])
    ranges.commit()
    ranges.execute("VACUUM")
    ranges.close()
    log(f"Range maps: cut south of 60° S {cut['south']:,}, north of 60° N {cut['north']:,} "
        f"(e.g. {sorted(names[row[-1]] for row in updates)[:20]}); dropped {len(dropped):,} that no longer "
        f"cover their countries {sorted(names[t] for t in dropped)[:40]}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--min-observations", type=int, default=3)
    parser.add_argument("--refresh", action="store_true")
    parser.add_argument("--ranges", type=Path, help="AnimalRanges.sqlite / PlantRanges.sqlite: cut the maps too")
    parser.add_argument("--min-coverage", type=float, default=0.3)
    args = parser.parse_args()

    db = sqlite3.connect(args.database)
    kingdom = dict(db.execute("SELECT key, value FROM meta")).get("kingdom", "animals")
    keys = dict(db.execute(f"SELECT id, key FROM region WHERE id IN ({','.join('?' * len(AQ))})", AQ))
    if keys.get("country:AQ") is None:
        log("No Antarctica in this catalog")
        return
    counts: dict[int, int] = {}
    for root in ROOTS[kingdom]:
        counts.update(species_counts(root, args.refresh))
    names = dict(db.execute("SELECT id, scientific_name FROM taxon"))
    observed = {tid: n for tid, n in counts.items() if n >= args.min_observations and tid in names}
    before = {tid for (tid,) in db.execute("SELECT taxon_id FROM region_taxon WHERE region_key = ?",
                                           (keys["country:AQ"],))}
    dropped, added = before - set(observed), set(observed) - before

    region_keys = [keys[i] for i in AQ if i in keys]
    db.execute(f"DELETE FROM region_taxon WHERE region_key IN ({','.join('?' * len(region_keys))})", region_keys)
    db.executemany("INSERT INTO region_taxon (region_key, taxon_id, observation_count) VALUES (?, ?, ?)",
                   [(key, tid, n) for tid, n in observed.items() for key in region_keys])
    # An added species no longer lives only in another region.
    for column, region_id in zip(("endemic_country", "endemic_subregion", "endemic_continent"), AQ):
        db.executemany(f"UPDATE taxon SET {column} = NULL WHERE id = ? AND {column} IS NOT NULL AND {column} != ?",
                       [(tid, region_id) for tid in added])
    changed = [(tid,) for tid in dropped | added]
    db.executemany("""UPDATE taxon SET region_count = (
            SELECT count(*) FROM region_taxon rt JOIN region r ON r.key = rt.region_key
            WHERE r.kind = 'country' AND rt.taxon_id = taxon.id) WHERE id = ?""", changed)
    db.execute("UPDATE region SET taxon_count = (SELECT count(*) FROM region_taxon rt WHERE rt.region_key = region.key)")
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('antarctica', ?)",
               (f"iNaturalist observations south of 60° S, ≥ {args.min_observations}",))
    db.commit()
    db.execute("VACUUM")
    log(f"Antarctica: {len(observed):,} species (was {len(before):,}); dropped {len(dropped):,} "
        f"{sorted(names[t] for t in dropped)[:40]}; added {len(added):,} {sorted(names[t] for t in added)[:40]}")
    if args.ranges:
        cut_polar_mirrors(db, args.ranges, set(observed), args.min_coverage, names)


if __name__ == "__main__":
    main()
