#!/usr/bin/env python3
"""Mark introduced and invasive species per country from GRIIS, the Global Register of
Introduced and Invasive Species (IUCN SSC Invasive Species Specialist Group, one checklist per
country on GBIF; CC BY 4.0, three CC0).

    python3 DataPipeline/griis.py AnimalGuide/Resources/AnimalGuide.sqlite
    python3 DataPipeline/griis.py AnimalGuide/Resources/PlantGuide.sqlite   # after plant_native_status.py

Each checklist lists the alien species of one country (`countryCode`), with `isInvasive`
(or, in the US lists, `degreeOfEstablishment`) where there is evidence of impact. Lists of
part of a country (Hawaii, the Canary Islands, Galápagos) are used only where the country has
no national list. Species native in part of a country ('Native|Alien') or of unknown origin
are left out. Names are matched on the canonical name (author dropped)
of `scientificName`, else `acceptedNameUsage`, against `taxon.scientific_name`.

`region_taxon.introduced` per country row: 0 native, 1 introduced, 2 introduced and invasive.
Animals had no status: their rows on a checklist become 1 or 2, the others stay NULL
(unknown, mostly native). Plants keep WCVP's native/introduced (`plant_native_status.py`), and
GRIIS turns introduced (or unknown) rows into invasive ones; a row WCVP calls native stays
native (native somewhere in a large country, invasive elsewhere in it). Species only on a
checklist are not added to a country.

Subregions and continents: native when native in one of their countries the species lives
in; otherwise the highest status, when every country has a status (animals) or at least one
does (plants, where WCVP covers almost every country).

Checklists are cached in `.cache/griis/`.
"""

import argparse
import csv
import io
import json
import re
import sqlite3
import urllib.request
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

from build_database import log

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "griis"
GBIF = "https://api.gbif.org/v1"
ISSG = "cdef28b1-db4e-4c58-aa71-3c5238c2d0b5"   # GBIF publisher key of the ISSG
NATIVE, INTRODUCED, INVASIVE = 0, 1, 2


def get_json(url: str):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"}),
                                timeout=120) as resp:
        return json.load(resp)


def checklists() -> list[dict]:
    """The GRIIS checklists published by the ISSG: key, title, license, archive URL."""
    path = CACHE / "datasets.json"
    if path.exists():
        return json.loads(path.read_text())
    result, offset = [], 0
    while True:
        page = get_json(f"{GBIF}/organization/{ISSG}/publishedDataset?limit=100&offset={offset}")
        for d in page["results"]:
            if not d["title"].startswith("Global Register of Introduced and Invasive Species"):
                continue
            archive = next((e["url"] for e in d.get("endpoints", []) if e["type"] == "DWC_ARCHIVE"), None)
            if archive:
                result.append({"key": d["key"], "title": d["title"], "license": d.get("license"), "url": archive})
        offset += 100
        if page.get("endOfRecords", True):
            break
    CACHE.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result, indent=1))
    return result


def download(dataset: dict) -> Path:
    path = CACHE / f"{dataset['key']}.zip"
    if not path.exists():
        req = urllib.request.Request(dataset["url"], headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
        with urllib.request.urlopen(req, timeout=300) as resp:
            path.write_bytes(resp.read())
    return path


def read_table(z: zipfile.ZipFile, name: str) -> list[dict]:
    match = next((n for n in z.namelist() if n.lower().endswith(name)), None)
    if not match:
        return []
    text = z.read(match).decode("utf-8", errors="replace")
    return list(csv.DictReader(io.StringIO(text), delimiter="\t", quoting=csv.QUOTE_NONE))


RANK_WORDS = {"subsp.", "ssp.", "var.", "f.", "subvar.", "cv."}


def canonical(name: str) -> str | None:
    """'Acacia aulacocarpa A.Cunn. ex Benth.' -> 'Acacia aulacocarpa'; keeps infraspecific
    epithets ('Sus scrofa domesticus') and hybrids ('Mentha × piperita')."""
    words = (name or "").replace("\u00d7", " \u00d7 ").split()
    if len(words) < 2 or not words[0][:1].isupper():
        return None
    out = [words[0]]
    for w in words[1:]:
        if w == "\u00d7" or w.lower() == "x":
            out.append("\u00d7")
            continue
        if w in RANK_WORDS:
            continue
        if not re.fullmatch(r"[a-z][a-z\-]+", w):
            break
        out.append(w)
    return " ".join(out) if len(out) > 1 else None


def is_partial(title: str) -> bool:
    """Lists of part of a country: 'Hawaii, United States', 'Tenerife, Islas Canarias, Spain',
    'Galápagos Islands, Ecuador'. The contiguous US list is the national one."""
    place = title.split(" - ", 1)[-1]
    return "," in place and "Contiguous" not in place


def statuses(datasets: list[dict]) -> dict[tuple[str, str], int]:
    """{(ISO country code, canonical name): INTRODUCED or INVASIVE}. A country with a national
    list uses that only: island lists share their country's code, and a species introduced
    on Hawaii or the Canaries (the cardinal, the house finch) is native on the mainland.
    Countries with only partial lists (Solomon Islands, Marshall Islands) use those."""
    per_dataset: list[tuple[bool, dict]] = []
    for n, dataset in enumerate(datasets, 1):
        try:
            z = zipfile.ZipFile(download(dataset))
        except Exception as exc:
            log(f"  {dataset['title']}: {exc}")
            continue
        taxa = {row["id"]: row for row in read_table(z, "taxon.txt")}
        invasive = {row["id"] for row in read_table(z, "speciesprofile.txt")
                    if (row.get("isInvasive") or "").strip().lower() in {"invasive", "yes"}}
        records: dict[tuple[str, str], int] = {}
        for row in read_table(z, "distribution.txt"):
            taxon = taxa.get(row.get("id"))
            code = (row.get("countryCode") or "").strip().upper()
            if not taxon or len(code) != 2 or (row.get("occurrenceStatus") or "present").strip().lower() != "present":
                continue
            means = (row.get("establishmentMeans") or "").strip().lower()
            # 'Native|Alien': native in part of the country; cryptogenic: origin unknown.
            if re.search(r"(^|\|)\s*native", means) or not ("alien" in means or "introduced" in means):
                continue
            degree = (row.get("degreeOfEstablishment") or "").lower()   # US lists (RIIS)
            status = INVASIVE if row["id"] in invasive or "invasive" in degree else INTRODUCED
            for name in {canonical(taxon.get("scientificName")), canonical(taxon.get("acceptedNameUsage"))} - {None}:
                records[(code, name)] = max(records.get((code, name), 0), status)
        per_dataset.append((is_partial(dataset["title"]), records))
        if n % 50 == 0:
            log(f"  {n}/{len(datasets)} checklists")
    national = {code for partial, records in per_dataset if not partial for code, _ in records}
    result: dict[tuple[str, str], int] = {}
    for partial, records in per_dataset:
        for (code, name), status in records.items():
            if partial and code in national:
                continue
            result[(code, name)] = max(result.get((code, name), 0), status)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    args = parser.parse_args()

    datasets = checklists()
    log(f"{len(datasets)} GRIIS checklists ({dict(Counter(d['license'] for d in datasets))})")
    records = statuses(datasets)
    log(f"{len(records):,} country-species records")

    db = sqlite3.connect(args.database)
    kingdom = dict(db.execute("SELECT key, value FROM meta")).get("kingdom", "animals")
    if "introduced" not in {row[1] for row in db.execute("PRAGMA table_info(region_taxon)")}:
        db.execute("ALTER TABLE region_taxon ADD COLUMN introduced INTEGER")
    if kingdom == "animals":
        db.execute("UPDATE region_taxon SET introduced = NULL")
    else:
        db.execute(f"UPDATE region_taxon SET introduced = {INTRODUCED} WHERE introduced = {INVASIVE}")
    names = defaultdict(list)
    for tid, name in db.execute("SELECT id, scientific_name FROM taxon"):
        names[name].append(tid)
    countries = {iso: key for key, iso in db.execute("SELECT key, iso_code FROM region WHERE kind = 'country' "
                                                     "AND iso_code IS NOT NULL")}
    current = {(k, t): s for k, t, s in db.execute(
        "SELECT region_key, taxon_id, introduced FROM region_taxon rt JOIN region r ON r.key = rt.region_key "
        "WHERE r.kind = 'country'")}
    updates, matched, stats = [], set(), Counter()
    for (code, name), status in records.items():
        key = countries.get(code)
        for tid in names.get(name, []) if key else []:
            matched.add(name)
            if (key, tid) not in current:
                stats["not in that country"] += 1
                continue
            if current[(key, tid)] == NATIVE:
                stats["native per WCVP"] += 1
                continue
            updates.append((status, key, tid))
            stats["invasive" if status == INVASIVE else "introduced"] += 1
    db.executemany("UPDATE region_taxon SET introduced = ? WHERE region_key = ? AND taxon_id = ?", updates)
    log(f"Matched {len(matched):,} of {len({n for _, n in records}):,} names; country rows: {dict(stats)}")

    # Subregions and continents from their countries.
    parent = dict(db.execute("SELECT key, parent_id FROM region"))
    key_of = dict(db.execute("SELECT id, key FROM region"))
    continent_key = {name: key for key, name in db.execute("SELECT key, continent FROM region WHERE kind = 'continent'")}
    up = {key: (key_of[parent[key]], continent_key[cont])
          for key, cont in db.execute("SELECT key, continent FROM region WHERE kind = 'country'")}
    per_aggregate: dict[tuple[int, int], list] = defaultdict(list)
    for key, tid, status in db.execute(
            "SELECT region_key, taxon_id, introduced FROM region_taxon rt JOIN region r ON r.key = rt.region_key "
            "WHERE r.kind = 'country'"):
        for aggregate in up[key]:
            per_aggregate[(aggregate, tid)].append(status)
    rows = []
    for (aggregate, tid), values in per_aggregate.items():
        known = [v for v in values if v is not None]
        if NATIVE in known:
            status = NATIVE
        elif known and (kingdom != "animals" or len(known) == len(values)):
            status = max(known)
        else:
            status = None
        rows.append((status, aggregate, tid))
    db.executemany("UPDATE region_taxon SET introduced = ? WHERE region_key = ? AND taxon_id = ?", rows)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('invasive_status', "
               "'GRIIS (IUCN SSC ISSG) via GBIF, CC BY 4.0')")
    db.commit()
    log("Rows by status: " + str(dict(db.execute(
        "SELECT coalesce(introduced, -1), count(*) FROM region_taxon rt JOIN region r ON r.key = rt.region_key "
        "WHERE r.kind = 'country' GROUP BY 1"))))
    db.execute("VACUUM")


if __name__ == "__main__":
    main()
