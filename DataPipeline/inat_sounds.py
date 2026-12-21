#!/usr/bin/env python3
"""Fetch and apply the list of Creative Commons animal recordings on iNaturalist.

The app ships this list so it can show and batch-download recordings without asking the
API which ones exist. The audio files themselves are not bundled.

    python3 DataPipeline/inat_sounds.py fetch AnimalGuide/Resources/AnimalGuide.sqlite
    python3 DataPipeline/inat_sounds.py apply AnimalGuide/Resources/AnimalGuide.sqlite

`fetch` writes `DataPipeline/taxon_sounds.csv.gz` (committed) and caches API answers in
`DataPipeline/.cache/sounds/`, so an interrupted run resumes where it stopped.

After a catalog rebuild, `fetch --missing` keeps the species already in the committed list
and asks the API only for catalog species that are not in it (new ids from splits and
renames): a few minutes instead of an hour, and it needs no local cache.
`apply` (re)writes the `taxon_sound` and `taxon_sound_count` tables in `AnimalSounds.sqlite`
next to the catalog (see companions.py).
"""

import argparse
import csv
import gzip
import json
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from companions import SOUNDS, SOUNDS_TABLES, companion_path, move_out

DATA = Path(__file__).with_name("taxon_sounds.csv.gz")
CACHE = Path(__file__).with_name(".cache") / "sounds"
API = "https://api.inaturalist.org/v1"
# v2 returns only the listed fields: about 1 % of v1's response size.
API_V2 = "https://api.inaturalist.org/v2"
OBSERVATION_FIELDS = ("id,taxon.id,taxon.ancestor_ids,"
                      "sounds.id,sounds.file_url,sounds.license_code,sounds.attribution,sounds.hidden")
LICENSES = ["cc0", "cc-by", "cc-by-sa", "cc-by-nd", "cc-by-nc", "cc-by-nc-sa", "cc-by-nc-nd"]
ANIMALIA = 1
PAGE = 200
# iNaturalist asks API clients for about one request per second.
DELAY = 1.0
URL_PREFIX = "https://static.inaturalist.org/sounds/"
FIELDS = ["taxon_id", "position", "sound_id", "observation_id", "url", "license", "attribution"]

_last_request = 0.0


def get_json(path: str, params: dict, api: str = API) -> dict:
    global _last_request
    url = f"{api}/{path}?{urllib.parse.urlencode(params)}"
    for attempt in range(8):
        wait = _last_request + DELAY - time.monotonic()
        if wait > 0:
            time.sleep(wait)
        _last_request = time.monotonic()
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
            with urllib.request.urlopen(req, timeout=120) as resp:
                return json.load(resp)
        except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as error:
            status = getattr(error, "code", None)
            if status is not None and status < 500 and status != 429:
                raise
            pause = min(300, 5 * 2 ** attempt)
            print(f"  {error}; retrying in {pause}s", file=sys.stderr)
            time.sleep(pause)
    raise RuntimeError(f"Giving up on {url}")


def base_params() -> dict:
    return {"sounds": "true", "sound_license": ",".join(LICENSES), "verifiable": "true"}


def species_counts() -> dict[int, int]:
    """Observations with a CC recording per animal species."""
    path = CACHE / "species_counts.json"
    if path.exists():
        return {int(k): v for k, v in json.loads(path.read_text()).items()}
    counts: dict[int, int] = {}
    page = 1
    while True:
        data = get_json("observations/species_counts",
                        {**base_params(), "taxon_id": ANIMALIA, "per_page": 500, "page": page})
        for row in data["results"]:
            counts[row["taxon"]["id"]] = row["count"]
        print(f"species counts: page {page}, {len(counts):,} of {data['total_results']:,}")
        if not data["results"] or len(counts) >= data["total_results"]:
            break
        page += 1
    path.write_text(json.dumps(counts))
    return counts


def recordings(observation: dict) -> list[dict]:
    """The observation's playable CC recordings, as stored in the CSV."""
    found = []
    for sound in observation.get("sounds") or []:
        license = (sound.get("license_code") or "").lower()
        attribution = (sound.get("attribution") or "").strip()
        url = sound.get("file_url") or ""
        if sound.get("hidden") or license not in LICENSES or not attribution:
            continue
        parsed = urllib.parse.urlparse(url)
        if parsed.scheme != "https" or not parsed.netloc:
            continue
        found.append({"sound_id": sound["id"], "observation_id": observation["id"],
                      "url": url, "license": license, "attribution": attribution})
    return found


def observations(params: dict) -> list[dict]:
    return get_json("observations", {**params, "fields": OBSERVATION_FIELDS}, api=API_V2)["results"]


def matches(observation: dict, requested: set[int]) -> set[int]:
    taxon = observation.get("taxon") or {}
    return requested.intersection([taxon.get("id")] + (taxon.get("ancestor_ids") or []))


def fetch_popular(taxon_id: int, limit: int) -> list[dict]:
    """The most faved recordings of a species with many."""
    path = CACHE / "popular" / f"{taxon_id}.json"
    if path.exists():
        return json.loads(path.read_text())
    found: list[dict] = []
    for quality in ("research", "needs_id"):
        for observation in observations({**base_params(), "taxon_id": taxon_id, "quality_grade": quality,
                                         "order_by": "votes", "per_page": limit}):
            if matches(observation, {taxon_id}):
                found += recordings(observation)
        if len(found) >= limit:
            break
    seen: set[int] = set()
    found = [r for r in found if r["sound_id"] not in seen and not seen.add(r["sound_id"])][:limit]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(found))
    return found


def fetch_batch(batch: list[int]) -> dict[int, list[dict]]:
    """Every recording of a few rarely recorded species, newest first."""
    path = CACHE / "batches" / f"{batch[0]}_{len(batch)}.json"
    if path.exists():
        return {int(k): v for k, v in json.loads(path.read_text()).items()}
    requested = set(batch)
    found: dict[int, list[dict]] = {taxon: [] for taxon in batch}
    cursor = None
    while True:
        params = {**base_params(), "taxon_id": ",".join(map(str, batch)), "per_page": PAGE,
                  "order_by": "id", "order": "desc"}
        if cursor:
            params["id_below"] = cursor
        page = observations(params)
        for observation in page:
            for taxon in matches(observation, requested):
                found[taxon] += recordings(observation)
        if len(page) < PAGE:
            break
        cursor = page[-1]["id"]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(found))
    return found


def committed_lists() -> dict[int, list[dict]]:
    """The recordings per species in the committed taxon_sounds.csv.gz."""
    lists: dict[int, list[dict]] = {}
    if not DATA.exists():
        return lists
    with gzip.open(DATA, "rt", encoding="utf-8") as handle:
        for r in csv.DictReader(handle):
            lists.setdefault(int(r["taxon_id"]), []).append(
                {"sound_id": int(r["sound_id"]), "observation_id": int(r["observation_id"]), "url": r["url"],
                 "license": r["license"], "attribution": r["attribution"]})
    return lists


def fetch(database: Path, limit: int, missing_only: bool = False) -> None:
    CACHE.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(database) as connection:
        catalog = {row[0] for row in connection.execute("SELECT id FROM taxon")}
    counts = {taxon: n for taxon, n in species_counts().items() if taxon in catalog}
    lists: dict[int, list[dict]] = {}
    if missing_only:
        lists = {taxon: found for taxon, found in committed_lists().items() if taxon in counts}
        print(f"{len(lists):,} species kept from {DATA.name}")
    todo = {taxon: n for taxon, n in counts.items() if taxon not in lists}
    popular = sorted(taxon for taxon, n in todo.items() if n >= limit)
    rare = sorted(taxon for taxon, n in todo.items() if n < limit)

    # Pack rarely recorded species into requests of about one page each.
    batches: list[list[int]] = []
    current: list[int] = []
    size = 0
    for taxon in rare:
        if current and (size + counts[taxon] > PAGE or len(current) >= 100):
            batches.append(current)
            current, size = [], 0
        current.append(taxon)
        size += counts[taxon]
    if current:
        batches.append(current)
    print(f"{len(todo):,} catalog species with recordings to fetch: {len(popular):,} with at least {limit} "
          f"(one request each), {len(rare):,} in {len(batches):,} batches")

    for index, batch in enumerate(batches, 1):
        for taxon, found in fetch_batch(batch).items():
            lists[taxon] = found
        if index % 50 == 0:
            print(f"batches: {index:,} of {len(batches):,}", flush=True)
    for index, taxon in enumerate(popular, 1):
        lists[taxon] = fetch_popular(taxon, limit)
        if index % 100 == 0:
            print(f"popular species: {index:,} of {len(popular):,}", flush=True)

    rows = 0
    with gzip.open(DATA, "wt", newline="", encoding="utf-8") as handle:
        writer = csv.writer(handle)
        writer.writerow(FIELDS + ["observations"])
        for taxon in sorted(lists):
            seen: set[int] = set()
            unique = [r for r in lists[taxon] if r["sound_id"] not in seen and not seen.add(r["sound_id"])]
            for position, r in enumerate(unique[:limit]):
                url = r["url"].removeprefix(URL_PREFIX)
                writer.writerow([taxon, position, r["sound_id"], r["observation_id"], url, r["license"],
                                 r["attribution"], counts[taxon] if position == 0 else ""])
                rows += 1
    print(f"wrote {rows:,} recordings for {len(lists):,} species to {DATA}")


def apply(database: Path) -> None:
    with gzip.open(DATA, "rt", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))
    with sqlite3.connect(database) as connection:
        connection.executescript("""
            DROP TABLE IF EXISTS taxon_sound;
            DROP TABLE IF EXISTS taxon_sound_count;
            CREATE TABLE taxon_sound (
                taxon_id INTEGER NOT NULL,
                position INTEGER NOT NULL,
                sound_id INTEGER NOT NULL,
                observation_id INTEGER NOT NULL,
                url TEXT NOT NULL,          -- relative to https://static.inaturalist.org/sounds/ unless absolute
                license TEXT NOT NULL,
                attribution TEXT NOT NULL,
                PRIMARY KEY (taxon_id, position)
            ) WITHOUT ROWID;
            -- Observations with a CC recording on iNaturalist, which can exceed the bundled list.
            CREATE TABLE taxon_sound_count (
                taxon_id INTEGER PRIMARY KEY,
                observations INTEGER NOT NULL
            );
        """)
        connection.executemany(
            "INSERT INTO taxon_sound VALUES (?, ?, ?, ?, ?, ?, ?)",
            [(int(r["taxon_id"]), int(r["position"]), int(r["sound_id"]), int(r["observation_id"]),
              r["url"], r["license"], r["attribution"]) for r in rows])
        connection.executemany(
            "INSERT INTO taxon_sound_count VALUES (?, ?)",
            [(int(r["taxon_id"]), int(r["observations"])) for r in rows if r["observations"]])
    move_out(database, companion_path(database, SOUNDS), SOUNDS_TABLES)
    print(f"applied {len(rows):,} recordings to {companion_path(database, SOUNDS)}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["fetch", "apply"])
    parser.add_argument("database", type=Path)
    parser.add_argument("--limit", type=int, default=20,
                        help="recordings kept per species (default 20)")
    parser.add_argument("--missing", action="store_true",
                        help="fetch: keep the committed list and fetch only species missing from it")
    args = parser.parse_args()
    if args.command == "fetch":
        fetch(args.database, args.limit, args.missing)
    else:
        apply(args.database)


if __name__ == "__main__":
    main()
