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

Run after `build_database.py` (and `domestic_taxa.py`). Answers are cached in
`.cache/inat_antarctica_<taxon id>.json` (`--refresh` asks again).
"""

import argparse
import json
import sqlite3
import time
import urllib.parse
import urllib.request
from pathlib import Path

from build_links import USER_AGENT, log

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"
API = "https://api.inaturalist.org/v1/observations/species_counts"
ROOTS = {"animals": [1], "plants": [47126, 47170]}   # Animalia; Plantae, Fungi
AQ = ("country:AQ", "subregion:antarctica", "continent:antarctica")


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


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--min-observations", type=int, default=3)
    parser.add_argument("--refresh", action="store_true")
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


if __name__ == "__main__":
    main()
