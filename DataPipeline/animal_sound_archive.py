#!/usr/bin/env python3
"""Add recordings from the Animal Sound Archive (Tierstimmenarchiv, Museum für Naturkunde Berlin)
for animals that still have few recordings.

    python3 DataPipeline/animal_sound_archive.py fetch AnimalGuide/Resources/AnimalGuide.sqlite
    python3 DataPipeline/animal_sound_archive.py apply AnimalGuide/Resources/AnimalGuide.sqlite  # after xeno_canto.py apply

The archive publishes its catalogue on GBIF (dataset b7ec1bf8-819b-11e2-bad2-00145eb45e9a,
about 16,000 recordings of birds, mammals, insects and frogs, mostly CC BY-NC-SA). The MP3
links there are dead since the archive moved to suche.tierstimmenarchiv.de; the same files are
served there by their catalogue number (`download_short.mp3?unique_identifier=TSA:...`).
`fetch` pages through the whole dataset and writes `DataPipeline/animal_sound_archive.csv.gz`
(committed) with the recordings of catalog species. `apply` adds up to `--per-species` of them
to each species with fewer than `--below` recordings (iNaturalist and Xeno-canto), after the
others. Rows have `sound_id` and `observation_id` below -10,000,000,000 (minus 10^10 plus the
GBIF occurrence key) and their archive page in `page_url`, a column this adds to `taxon_sound`.
"""

import argparse
import csv
import gzip
import json
import sqlite3
import time
import urllib.parse
import urllib.request
from collections import defaultdict
from pathlib import Path

from build_database import log
from companions import SOUNDS, companion_path
from xeno_canto import license_code

HERE = Path(__file__).resolve().parent
DATA = HERE / "animal_sound_archive.csv.gz"
CACHE = HERE / ".cache" / "animal_sound_archive"
GBIF = "https://api.gbif.org/v1/occurrence/search"
DATASET = "b7ec1bf8-819b-11e2-bad2-00145eb45e9a"
SITE = "https://suche.tierstimmenarchiv.de"
ID_OFFSET = 10_000_000_000
FIELDS = ["taxon_id", "gbif_key", "catalog_number", "license", "attribution"]
PAGE = 300


def get(params: dict) -> dict:
    url = f"{GBIF}?{urllib.parse.urlencode(params)}"
    for attempt in range(6):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
            with urllib.request.urlopen(request, timeout=120) as resp:
                return json.load(resp)
        except Exception as exc:
            log(f"  {exc}; retrying")
            time.sleep(10 * (attempt + 1))
    raise RuntimeError(f"GBIF did not answer: {url}")


def fetch(args) -> None:
    db = sqlite3.connect(args.database)
    taxa = {name: tid for tid, name in db.execute(
        "SELECT id, scientific_name FROM taxon WHERE rank = 'species' AND coalesce(domestic, 0) = 0")}
    CACHE.mkdir(parents=True, exist_ok=True)
    rows, offset = [], 0
    while True:
        path = CACHE / f"page_{offset}.json"
        if path.exists():
            data = json.loads(path.read_text())
        else:
            data = get(dict(datasetKey=DATASET, mediaType="Sound", limit=PAGE, offset=offset))
            path.write_text(json.dumps(data))
            time.sleep(0.5)
        for occurrence in data["results"]:
            tid = taxa.get(occurrence.get("species"))
            number = occurrence.get("catalogNumber")
            sound = next((m for m in occurrence.get("media", []) if m.get("type") == "Sound"), None)
            code = license_code((sound or {}).get("license"))
            if not (tid and number and code):
                continue
            recordist = occurrence.get("recordedBy") or "Museum für Naturkunde Berlin"
            rows.append(dict(taxon_id=tid, gbif_key=occurrence["key"], catalog_number=number, license=code,
                             attribution=f"(c) {recordist}, Animal Sound Archive Berlin "
                                         f"({code.upper().replace('CC-', 'CC ')})"))
        offset += PAGE
        if data.get("endOfRecords") or offset >= data.get("count", 0):
            break
    with gzip.open(DATA, "wt", newline="") as f:
        writer = csv.DictWriter(f, FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    log(f"{len(rows):,} recordings of {len({r['taxon_id'] for r in rows}):,} catalog species -> {DATA.name}")


def apply(args) -> None:
    with gzip.open(DATA, "rt", newline="") as f:
        by_taxon = defaultdict(list)
        for row in csv.DictReader(f):
            by_taxon[int(row["taxon_id"])].append(row)
    sounds = sqlite3.connect(companion_path(args.database, SOUNDS))
    if "page_url" not in {r[1] for r in sounds.execute("PRAGMA table_info(taxon_sound)")}:
        sounds.execute("ALTER TABLE taxon_sound ADD COLUMN page_url TEXT")
    sounds.execute("DELETE FROM taxon_sound WHERE sound_id <= ?", (-ID_OFFSET,))
    counts = dict(sounds.execute("SELECT taxon_id, count(*) FROM taxon_sound GROUP BY taxon_id"))
    next_position = dict(sounds.execute("SELECT taxon_id, max(position) + 1 FROM taxon_sound GROUP BY taxon_id"))
    out = []
    for tid, rows in by_taxon.items():
        if counts.get(tid, 0) >= args.below:
            continue
        for row in rows[:args.per_species]:
            position = next_position.get(tid, 0)
            next_position[tid] = position + 1
            sound_id = -(ID_OFFSET + int(row["gbif_key"]))
            number = urllib.parse.quote(row["catalog_number"], safe=":")
            out.append((tid, position, sound_id, sound_id,
                        f"{SITE}/download_short.mp3?unique_identifier={number}", row["license"], row["attribution"],
                        f"{SITE}/showdetails.html?unique_identifier={number}"))
    sounds.executemany("INSERT INTO taxon_sound (taxon_id, position, sound_id, observation_id, url, license, "
                       "attribution, page_url) VALUES (?,?,?,?,?,?,?,?)", out)
    sounds.commit()
    sounds.execute("VACUUM")
    log(f"Added {len(out):,} Animal Sound Archive recordings of {len({r[0] for r in out}):,} species")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["fetch", "apply"])
    parser.add_argument("database", type=Path)
    parser.add_argument("--below", type=int, default=5)
    parser.add_argument("--per-species", type=int, default=6)
    args = parser.parse_args()
    fetch(args) if args.command == "fetch" else apply(args)


if __name__ == "__main__":
    main()
