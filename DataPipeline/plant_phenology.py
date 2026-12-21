#!/usr/bin/env python3
"""Add flowering, fruiting and mushroom-season months to the plant catalog from iNaturalist
observations.

    python3 DataPipeline/plant_phenology.py AnimalGuide/Resources/PlantGuide.sqlite \
        [--min-observations 2000] [--fetch-only]

Flowering plants: `/v1/observations/popular_field_values` counts the verifiable observations
annotated "Plant Phenology: Flowers" and "… Fruits or Seeds" per month of the year. Fungi:
`/v1/observations/histogram` counts all verifiable observations per month (mushrooms are
mostly photographed while they fruit). Lichens, mosses, ferns and conifers are skipped.

Months differ between the hemispheres, so each species is queried in the hemisphere where
most of its observations are (from the catalog's per-country counts) and the hemisphere is
stored with the months.

Writes `plant_trait.flowering`, `plant_trait.fruiting` (12 digits, January first, each the
month's count scaled to the peak month: "000136984100") and `plant_trait.season_hemisphere`
("N"/"S"). A histogram is only kept with at least `--min-annotations` observations.

Only species with at least `--min-observations` iNaturalist observations are queried
(about one request per species at ≤ 1 request/s); answers are cached in
`.cache/phenology/<taxon id>.json`, so a later run with a lower threshold only fetches the
new ones. The counts are observation counts, not creative work (see DATA_LICENSES.md).
"""

import argparse
import json
import sqlite3
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from pathlib import Path

from build_links import USER_AGENT, log
from plant_traits import clear_source, drop_empty_rows, set_sources

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "phenology"
API = "https://api.inaturalist.org/v1"
PHENOLOGY_ATTRIBUTE = 12      # "Plant Phenology"
FLOWERS, FRUITS = 13, 14      # its values "Flowers", "Fruits or Seeds"
BOXES = {"N": dict(swlat=0, swlng=-180, nelat=90, nelng=180),
         "S": dict(swlat=-90, swlng=-180, nelat=0, nelng=180)}

_last_request = 0.0


def get(path: str, params: dict) -> dict:
    global _last_request
    url = f"{API}/{path}?{urllib.parse.urlencode(params)}"
    for attempt in range(8):
        time.sleep(max(0.0, _last_request + 1.05 - time.monotonic()))
        _last_request = time.monotonic()
        try:
            request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.load(response)
        except urllib.error.HTTPError as error:
            wait = 60 if error.code == 429 else 5 * (attempt + 1)
            log(f"  HTTP {error.code} for {url}, retrying in {wait} s")
            time.sleep(wait)
        except (urllib.error.URLError, OSError, json.JSONDecodeError) as error:
            log(f"  {error} for {url}, retrying")
            time.sleep(5 * (attempt + 1))
    raise RuntimeError(f"iNaturalist keeps failing: {url}")


def hemispheres(db: sqlite3.Connection) -> dict[int, str]:
    """'S' for taxa with most of their observations in countries south of the equator."""
    north: dict[int, int] = defaultdict(int)
    south: dict[int, int] = defaultdict(int)
    for taxon_id, lat, count in db.execute("""
            SELECT rt.taxon_id, r.label_lat, rt.observation_count FROM region_taxon rt
            JOIN region r ON r.key = rt.region_key WHERE r.kind = 'country'"""):
        (south if (lat or 0) < 0 else north)[taxon_id] += count
    return {t: "S" for t in south if south[t] > north.get(t, 0)}


def months(counts: dict) -> list[int]:
    return [int((counts or {}).get(str(m), 0)) for m in range(1, 13)]


def fetch(taxon_id: int, fungus: bool, hemisphere: str) -> dict:
    path = CACHE / f"{taxon_id}.json"
    if path.exists():
        return json.loads(path.read_text())
    params = dict(taxon_id=taxon_id, verifiable="true", **BOXES[hemisphere])
    if fungus:
        data = get("observations/histogram", dict(params, interval="month_of_year", date_field="observed"))
        result = {"hemisphere": hemisphere, "observed": months(data["results"]["month_of_year"])}
    else:
        data = get("observations/popular_field_values", params)
        result = {"hemisphere": hemisphere}
        for row in data.get("results", []):
            if row["controlled_attribute"]["id"] != PHENOLOGY_ATTRIBUTE:
                continue
            value = row["controlled_value"]["id"]
            if value in (FLOWERS, FRUITS):
                result["flowers" if value == FLOWERS else "fruits"] = months(row.get("month_of_year"))
    CACHE.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result))
    return result


def scaled(counts: list[int] | None, minimum: int) -> str | None:
    if not counts or sum(counts) < minimum:
        return None
    peak = max(counts)
    return "".join(str(min(9, round(9 * c / peak))) for c in counts)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--min-observations", type=int, default=2000)
    parser.add_argument("--min-annotations", type=int, default=30)
    parser.add_argument("--fetch-only", action="store_true", help="fill the cache, don't write the catalog")
    parser.add_argument("--cached-only", action="store_true",
                        help="write what is cached so far, without fetching (while a --fetch-only run goes on)")
    args = parser.parse_args()

    db = sqlite3.connect(args.database)
    south = hemispheres(db)
    taxa = db.execute("""
        SELECT id, iconic_group FROM taxon
        WHERE iconic_group IN ('FloweringPlants', 'Fungi') AND observation_count >= ?
        ORDER BY observation_count DESC""", (args.min_observations,)).fetchall()
    log(f"{len(taxa):,} taxa with ≥ {args.min_observations:,} observations")
    results = {}
    for index, (taxon_id, group) in enumerate(taxa):
        if args.cached_only and not (CACHE / f"{taxon_id}.json").exists():
            continue
        results[taxon_id] = fetch(taxon_id, group == "Fungi", south.get(taxon_id, "N"))
        if index % 250 == 0 and not args.cached_only:
            log(f"  {index:,} / {len(taxa):,}")
    if args.fetch_only:
        return

    clear_source(db, "inaturalist_phenology", ["flowering", "fruiting", "season_hemisphere"])
    counts = defaultdict(int)
    for taxon_id, result in results.items():
        flowering = scaled(result.get("flowers"), args.min_annotations)
        fruiting = scaled(result.get("fruits") or result.get("observed"), args.min_annotations)
        if not (flowering or fruiting):
            continue
        db.execute("INSERT OR IGNORE INTO plant_trait (taxon_id) VALUES (?)", (taxon_id,))
        db.execute("UPDATE plant_trait SET flowering = ?, fruiting = ?, season_hemisphere = ? WHERE taxon_id = ?",
                   (flowering, fruiting, result["hemisphere"], taxon_id))
        set_sources(db, taxon_id, "inaturalist_phenology")
        counts["flowering"] += flowering is not None
        counts["fruiting"] += fruiting is not None
    drop_empty_rows(db)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('phenology', ?)",
               (f"iNaturalist observations, species with ≥ {args.min_observations} observations",))
    db.commit()
    db.execute("VACUUM")
    log(f"Months for {dict(counts)}")


if __name__ == "__main__":
    main()
