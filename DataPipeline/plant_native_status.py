#!/usr/bin/env python3
"""Mark where each plant is native or introduced, from the distribution table of Kew's World
Checklist of Vascular Plants (WCVP, CC BY 4.0).

    python3 DataPipeline/plant_native_status.py AnimalGuide/Resources/PlantGuide.sqlite

WCVP records each species' occurrence per "botanical country" (TDWG WGSRPD level 3, e.g.
`GER` Germany, `CAL` California) as native or introduced. `tdwg_l3_countries.csv` maps those
369 areas to the ISO codes of the app's countries (WGSRPD's own level-4 table, with its
outdated and wrong codes fixed: UK → GB, the former Yugoslavia, Czechia/Slovakia, Namibia,
Belarus, Latvia … French overseas departments are left out, since the app's France includes
them and a tropical plant should not read "native to France").

Writes `region_taxon.introduced` for the vascular plants (flowering plants, conifers, ferns):
0 = native there, 1 = introduced, NULL = not known (no WCVP record for that country, mosses,
fungi). A country is native when any of its areas is native; introduced when WCVP only has
introduced records there. Subregions and continents follow their countries: native when the
plant is native in one of their countries, introduced when it is only introduced in them.
Doubtful and extinct records are skipped. Run after `build_database.py --kingdom plants`
(the checklist is cached in `.cache/wcvp.zip`, shared with `plant_growth_forms.py`).
"""

import argparse
import csv
import io
import sqlite3
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

from build_links import log
from plant_growth_forms import download, species_key

HERE = Path(__file__).resolve().parent
L3_COUNTRIES = HERE / "tdwg_l3_countries.csv"
NATIVE, INTRODUCED = 0, 1


def l3_countries() -> dict[str, list[str]]:
    with L3_COUNTRIES.open(encoding="utf-8") as f:
        return {row["l3_code"]: row["iso_codes"].split() for row in csv.DictReader(f)}


def accepted_ids(zf: zipfile.ZipFile) -> dict[str, set[str]]:
    """Species name -> WCVP ids whose distribution counts for it: the accepted species and
    its accepted infraspecific taxa; a synonym's name points to its accepted taxon."""
    by_key: dict[str, set[str]] = defaultdict(set)
    synonyms: list[tuple[str, str]] = []
    with zf.open("wcvp_names.csv") as raw:
        for row in csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8"), delimiter="|"):
            key = species_key(f"{row['genus']} {row['species']}")
            if not key or not row["species"]:
                continue
            if row["taxon_status"] == "Accepted":
                by_key[key].add(row["plant_name_id"])
            elif row["accepted_plant_name_id"] and row["taxon_rank"] == "Species":
                synonyms.append((key, row["accepted_plant_name_id"]))
    for key, accepted in synonyms:
        if key not in by_key:
            by_key[key] = {accepted}
    return by_key


def distributions(zf: zipfile.ZipFile, mapping: dict[str, list[str]]) -> dict[str, dict[str, int]]:
    """WCVP id -> ISO country -> NATIVE / INTRODUCED (native wins)."""
    result: dict[str, dict[str, int]] = defaultdict(dict)
    with zf.open("wcvp_distribution.csv") as raw:
        for row in csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8"), delimiter="|"):
            if row["location_doubtful"] == "1" or row["extinct"] == "1":
                continue
            status = INTRODUCED if row["introduced"] == "1" else NATIVE
            countries = result[row["plant_name_id"]]
            for iso in mapping.get(row["area_code_l3"], []):
                countries[iso] = min(countries.get(iso, INTRODUCED), status)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    args = parser.parse_args()

    with zipfile.ZipFile(download()) as zf:
        ids = accepted_ids(zf)
        status_by_id = distributions(zf, l3_countries())
    log(f"WCVP: {len(ids):,} species names, distributions for {len(status_by_id):,} taxa")

    db = sqlite3.connect(args.database)
    columns = {row[1] for row in db.execute("PRAGMA table_info(region_taxon)")}
    if "introduced" not in columns:
        db.execute("ALTER TABLE region_taxon ADD COLUMN introduced INTEGER")
    db.execute("UPDATE region_taxon SET introduced = NULL")

    regions = {key: (kind, iso, region_id, parent)
               for key, region_id, kind, iso, parent in db.execute("SELECT key, id, kind, iso_code, parent_id FROM region")}
    key_by_id = {value[2]: key for key, value in regions.items()}
    # Every subregion and continent a country belongs to.
    ancestors: dict[int, list[int]] = {}
    for key, (kind, _, _, parent) in regions.items():
        if kind == "country":
            chain = []
            while parent and parent in key_by_id:
                chain.append(key_by_id[parent])
                parent = regions[key_by_id[parent]][3]
            ancestors[key] = chain

    statuses: dict[int, dict[str, int]] = {}
    for taxon_id, name in db.execute("""
            SELECT id, scientific_name FROM taxon WHERE iconic_group IN ('FloweringPlants', 'Conifers', 'Ferns')"""):
        merged: dict[str, int] = {}
        for wcvp_id in ids.get(species_key(name) or "", ()):
            for iso, status in status_by_id.get(wcvp_id, {}).items():
                merged[iso] = min(merged.get(iso, INTRODUCED), status)
        if merged:
            statuses[taxon_id] = merged
    log(f"{len(statuses):,} catalog plants with a WCVP distribution")

    updates = []
    counts = Counter()
    rows = db.execute("SELECT region_key, taxon_id FROM region_taxon").fetchall()
    by_taxon: dict[int, list[int]] = defaultdict(list)
    for region_key, taxon_id in rows:
        if taxon_id in statuses:
            by_taxon[taxon_id].append(region_key)
    for taxon_id, region_keys in by_taxon.items():
        countries = statuses[taxon_id]
        present = set(region_keys)
        higher: dict[int, int] = {}
        for region_key in region_keys:
            kind, iso, _, _ = regions[region_key]
            if kind != "country" or iso not in countries:
                continue
            status = countries[iso]
            updates.append((status, region_key, taxon_id))
            counts["native" if status == NATIVE else "introduced"] += 1
            for ancestor in ancestors.get(region_key, []):
                higher[ancestor] = min(higher.get(ancestor, INTRODUCED), status)
        for region_key, status in higher.items():
            if region_key in present:
                updates.append((status, region_key, taxon_id))
    db.executemany("UPDATE region_taxon SET introduced = ? WHERE region_key = ? AND taxon_id = ?", updates)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('native_status', 'WCVP (Kew) distributions, CC BY 4.0')")
    db.commit()
    db.execute("VACUUM")
    log(f"Country rows: {dict(counts)}; with subregions and continents {len(updates):,} rows")


if __name__ == "__main__":
    main()
