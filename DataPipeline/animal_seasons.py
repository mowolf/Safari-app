#!/usr/bin/env python3
"""Add the months an animal is seen to the animal catalog, from iNaturalist observations.

    python3 DataPipeline/animal_seasons.py AnimalGuide/Resources/AnimalGuide.sqlite \\
        [--min-observations 1000] [--fetch-only | --cached-only]

`/v1/observations/histogram` counts a species' verifiable observations per month of the year,
in the hemisphere where most of them are (from the catalog's per-country counts, as for the
plant seasons). Raw counts peak in May for nearly everything, because that is when most people
are out observing, so each month is divided by the observations of the species' whole group
(birds, insects, …) in the same hemisphere and month. What is left is the season: summer
visitors and butterflies rise and fall, residents stay flat.

Writes `taxon_season(taxon_id, months, hemisphere)`: 12 digits, January first, each month
scaled to the peak month ("000136984100"), and "N"/"S". A species needs at least
`--min-histogram` observations in that hemisphere. Run after `build_traits.py` (which does not
touch this table). One request per species at ≤ 1 request/s, cached in
`.cache/animal_seasons/<taxon id>.json`; a later run with a lower threshold only fetches the
new ones. The counts are observation counts, not creative work (see DATA_LICENSES.md).
"""

import argparse
import json
import sqlite3
from pathlib import Path

from build_links import log
from plant_phenology import BOXES, get, hemispheres, months

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "animal_seasons"
GROUP_TAXA = {"Mammalia": 40151, "Aves": 3, "Reptilia": 26036, "Amphibia": 20978, "Actinopterygii": 47178,
              "Insecta": 47158, "Arachnida": 47119, "Mollusca": 47115, "OtherAnimalia": 1}


def histogram(taxon_id: int, hemisphere: str, name: str) -> list[int]:
    path = CACHE / f"{name}.json"
    if path.exists():
        return json.loads(path.read_text())
    params = dict(taxon_id=taxon_id, verifiable="true", interval="month_of_year", date_field="observed",
                  **BOXES[hemisphere])
    result = months(get("observations/histogram", params)["results"]["month_of_year"])
    CACHE.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result))
    return result


def season(counts: list[int], baseline: list[int], minimum: int) -> str | None:
    if sum(counts) < minimum or min(baseline) <= 0:
        return None
    rates = [c / b for c, b in zip(counts, baseline)]
    peak = max(rates)
    return "".join(str(min(9, round(9 * r / peak))) for r in rates) if peak > 0 else None


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--min-observations", type=int, default=1000)
    parser.add_argument("--min-histogram", type=int, default=300)
    parser.add_argument("--fetch-only", action="store_true", help="fill the cache, don't write the catalog")
    parser.add_argument("--cached-only", action="store_true", help="write what is cached so far, without fetching")
    args = parser.parse_args()

    db = sqlite3.connect(args.database)
    south = hemispheres(db)
    taxa = db.execute("""SELECT id, iconic_group FROM taxon WHERE observation_count >= ? AND coalesce(domestic, 0) = 0
                         ORDER BY observation_count DESC""", (args.min_observations,)).fetchall()
    log(f"{len(taxa):,} animals with ≥ {args.min_observations:,} observations")
    baselines = {(group, hemi): histogram(tid, hemi, f"baseline_{group}_{hemi}")
                 for group, tid in GROUP_TAXA.items() for hemi in ("N", "S")}
    results = {}
    for index, (taxon_id, group) in enumerate(taxa):
        hemi = south.get(taxon_id, "N")
        if args.cached_only and not (CACHE / f"{taxon_id}_{hemi}.json").exists():
            continue
        results[taxon_id] = (hemi, group, histogram(taxon_id, hemi, f"{taxon_id}_{hemi}"))
        if index % 500 == 0 and not args.cached_only:
            log(f"  {index:,} / {len(taxa):,}")
    if args.fetch_only:
        return

    db.execute("DROP TABLE IF EXISTS taxon_season")
    db.execute("""CREATE TABLE taxon_season (
        taxon_id INTEGER PRIMARY KEY,
        months TEXT NOT NULL,          -- 12 digits, January first: the month's share of the peak (0-9)
        hemisphere TEXT NOT NULL       -- 'N' or 'S': where the months were counted
    ) WITHOUT ROWID""")
    rows = []
    for taxon_id, (hemi, group, counts) in results.items():
        value = season(counts, baselines[(group if group in GROUP_TAXA else "OtherAnimalia", hemi)],
                       args.min_histogram)
        if value:
            rows.append((taxon_id, value, hemi))
    db.executemany("INSERT INTO taxon_season VALUES (?, ?, ?)", rows)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('seasons', ?)",
               (f"iNaturalist observations per month, relative to the group's; ≥ {args.min_observations} observations",))
    db.commit()
    db.execute("VACUUM")
    year_round = sum(1 for _, m, _ in rows if min(int(c) for c in m) >= 5)
    log(f"Seasons for {len(rows):,} animals ({year_round:,} about the same all year)")


if __name__ == "__main__":
    main()
