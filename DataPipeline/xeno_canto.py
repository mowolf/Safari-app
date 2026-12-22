#!/usr/bin/env python3
"""Add Xeno-canto recordings for animals with few or no iNaturalist recordings.

    python3 DataPipeline/xeno_canto.py fetch AnimalGuide/Resources/AnimalGuide.sqlite
    python3 DataPipeline/xeno_canto.py apply AnimalGuide/Resources/AnimalGuide.sqlite   # after inat_sounds.py apply

Xeno-canto's own API needs a personal key; its recordings are also published on GBIF, one
dataset per group, with the audio URL, licence and recordist, which needs none. `fetch` asks
GBIF for up to `--per-species` MP3 recordings (WAV files are skipped: tens of MB) of each
catalog bird and frog with fewer than `--below` iNaturalist recordings and of every
grasshopper, cricket and katydid (Orthoptera), and writes `DataPipeline/xeno_canto_sounds.csv.gz` (committed). Answers are cached in
`.cache/xeno_canto/`.

`apply` appends them to `taxon_sound` in `AnimalSounds.sqlite`, after the iNaturalist ones.
Xeno-canto rows have negative `sound_id` and `observation_id` (minus the XC number), which
the app uses to link to the recording's Xeno-canto page instead of an iNaturalist
observation. Licences are per recording (mostly CC BY-NC-SA); the app's licence policy
decides which play, as for iNaturalist.
"""

import argparse
import csv
import gzip
import json
import re
import sqlite3
import time
import urllib.parse
import urllib.request
from pathlib import Path

from build_database import log
from companions import SOUNDS, companion_path

HERE = Path(__file__).resolve().parent
DATA = HERE / "xeno_canto_sounds.csv.gz"
CACHE = HERE / ".cache" / "xeno_canto"
GBIF = "https://api.gbif.org/v1/occurrence/search"
# Xeno-canto's GBIF datasets by catalog group. Bats are left out: almost all WAV, and ultrasonic.
DATASETS = {
    "Aves": "b1047888-ae52-4179-9dd5-5448ea342a24",
    "Amphibia": "bcf8d1fc-6bf0-4f57-9076-7d9ae2828ec2",
    "Orthoptera": "ecce3417-d4fd-4fab-9009-09ad3f3f62b3",
}
FIELDS = ["taxon_id", "xc", "url", "license", "attribution"]


def license_code(url: str | None) -> str | None:
    """'http://creativecommons.org/licenses/by-nc-sa/4.0/' -> 'cc-by-nc-sa'."""
    if not url:
        return None
    if "publicdomain/zero" in url:
        return "cc0"
    match = re.search(r"/licenses/([a-z\-]+)/", url)
    return f"cc-{match.group(1)}" if match else None


def fetch_species(name: str, limit: int, dataset: str = DATASETS["Aves"]) -> list[dict]:
    folder = CACHE if dataset == DATASETS["Aves"] else CACHE / dataset[:8]
    path = folder / f"{name.replace(' ', '_')}.json"
    if path.exists():
        return json.loads(path.read_text())
    params = dict(datasetKey=dataset, scientificName=name, mediaType="Sound", limit=60)
    url = f"{GBIF}?{urllib.parse.urlencode(params)}"
    for attempt in range(6):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"}),
                                        timeout=60) as resp:
                data = json.load(resp)
            break
        except Exception as exc:
            log(f"  {name}: {exc}; retrying")
            time.sleep(10 * (attempt + 1))
    else:
        return []
    result = []
    for occurrence in data.get("results", []):
        if occurrence.get("species") != name:
            continue   # GBIF matched a synonym or a higher rank
        number = (occurrence.get("catalogNumber") or "").removeprefix("XC")
        for media in occurrence.get("media", []):
            code = license_code(media.get("license"))
            if media.get("type") == "Sound" and media.get("format") == "audio/mpeg" and code and number.isdigit():
                recordist = media.get("creator") or occurrence.get("recordedBy") or "unknown"
                result.append({"xc": int(number), "url": media["identifier"], "license": code,
                               "attribution": f"(c) {recordist}, xeno-canto XC{number} ({code.upper().replace('CC-', 'CC ')})"})
                break
        if len(result) >= limit:
            break
    folder.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result))
    time.sleep(0.25)
    return result


def fetch(args) -> None:
    db = sqlite3.connect(args.database)
    db.execute("ATTACH DATABASE ? AS sounds", (str(companion_path(args.database, SOUNDS)),))
    taxa = db.execute("""
        SELECT t.id, t.scientific_name, CASE WHEN t.iconic_group = 'Insecta' THEN 'Orthoptera'
               ELSE t.iconic_group END FROM taxon t
        LEFT JOIN (SELECT taxon_id, count(*) n FROM sounds.taxon_sound GROUP BY taxon_id) s ON s.taxon_id = t.id
        WHERE t.rank = 'species' AND coalesce(t.domestic, 0) = 0 AND (
            (t.iconic_group IN ('Aves', 'Amphibia') AND coalesce(s.n, 0) < ?)
            OR (t.iconic_group = 'Insecta' AND t."order" = 'Orthoptera'))
        ORDER BY t.observation_count DESC""", (args.below,)).fetchall()
    log(f"Asking GBIF for Xeno-canto recordings of {len(taxa):,} species")
    rows, found = [], 0
    for index, (tid, name, group) in enumerate(taxa, 1):
        recordings = fetch_species(name, args.per_species, DATASETS[group])
        found += bool(recordings)
        rows += [dict(taxon_id=tid, **r) for r in recordings]
        if index % 500 == 0:
            log(f"  {index:,} / {len(taxa):,}: {found:,} species with recordings")
    with gzip.open(DATA, "wt", newline="") as f:
        writer = csv.DictWriter(f, FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    log(f"{len(rows):,} recordings of {found:,} species -> {DATA.name}")


def apply(args) -> None:
    with gzip.open(DATA, "rt", newline="") as f:
        rows = list(csv.DictReader(f))
    sounds = sqlite3.connect(companion_path(args.database, SOUNDS))
    # Xeno-canto rows only (the Animal Sound Archive's are below -10^10).
    sounds.execute("DELETE FROM taxon_sound WHERE sound_id < 0 AND sound_id > -10000000000")
    next_position = dict(sounds.execute("SELECT taxon_id, max(position) + 1 FROM taxon_sound GROUP BY taxon_id"))
    out = []
    for row in rows:
        tid = int(row["taxon_id"])
        position = next_position.get(tid, 0)
        next_position[tid] = position + 1
        xc = int(row["xc"])
        out.append((tid, position, -xc, -xc, row["url"], row["license"], row["attribution"]))
    sounds.executemany("INSERT INTO taxon_sound (taxon_id, position, sound_id, observation_id, url, license, attribution) "
                       "VALUES (?,?,?,?,?,?,?)", out)
    sounds.commit()
    sounds.execute("VACUUM")
    log(f"Added {len(out):,} Xeno-canto recordings of {len({r[0] for r in out}):,} species")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["fetch", "apply"])
    parser.add_argument("database", type=Path)
    parser.add_argument("--below", type=int, default=5, help="iNaturalist recordings below which to add Xeno-canto")
    parser.add_argument("--per-species", type=int, default=8)
    args = parser.parse_args()
    fetch(args) if args.command == "fetch" else apply(args)


if __name__ == "__main__":
    main()
