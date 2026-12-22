#!/usr/bin/env python3
"""Habitat and body size of aquatic animals from WoRMS, the World Register of Marine Species
(CC BY 4.0).

    python3 DataPipeline/worms.py AnimalGuide/Resources/AnimalGuide.sqlite [--fetch-only]

Run after build_traits.py, which rewrites `taxon_trait`. About 20,000 catalog species, mostly
molluscs, crustaceans, corals, sea urchins, sponges and worms, have no habitat: none of the trait
datasets cover them. WoRMS records for each species whether it lives in the sea, brackish
water, fresh water or on land, and for many marine ones a body size. This matches the catalog
names (`AphiaRecordsByMatchNames`, 50 per request), then reads the attributes of the aquatic
matches with at least `--min-observations` (`AphiaAttributesByAphiaID`, slow, and only about
one in ten has a size). Answers are cached in `.cache/worms/`.

Only empty fields are filled:
    habitats    sea (marine), freshwater, coast (only brackish); land-only species are skipped
    lifestyle   water, for species that live only in water
    length_cm   the largest "Body size" in cm or mm (maximum, or untyped); not for corals,
                sponges and other colonies, where it is the size of the colony
and "WoRMS" is added to `sources`.
"""

import argparse
import json
import sqlite3
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from build_database import log

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "worms"
API = "https://www.marinespecies.org/rest/"
BATCH = 50
# Groups the trait datasets already cover, and insects and spiders (few in WoRMS).
SKIPPED_GROUPS = ("Aves", "Mammalia", "Reptilia", "Amphibia", "Insecta", "Arachnida")
COLONIAL_PHYLA = ("Cnidaria", "Porifera", "Bryozoa")
WORKERS = 3


def get(path: str):
    for attempt in range(6):
        try:
            request = urllib.request.Request(API + path, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
            with urllib.request.urlopen(request, timeout=120) as resp:
                body = resp.read()
            time.sleep(0.2)
            return json.loads(body) if body.strip() else None
        except urllib.error.HTTPError as exc:
            if exc.code in (204, 404):
                return None
            log(f"  {exc}; retrying")
        except Exception as exc:
            log(f"  {exc}; retrying")
        time.sleep(10 * (attempt + 1))
    raise RuntimeError(f"WoRMS did not answer: {path}")


def match(names: list[str]) -> dict[str, dict]:
    path = CACHE / "match.json"
    known = json.loads(path.read_text()) if path.exists() else {}
    todo = [n for n in names if n not in known]
    for start in range(0, len(todo), BATCH):
        batch = todo[start:start + BATCH]
        query = urllib.parse.urlencode([("scientificnames[]", n) for n in batch] + [("marine_only", "false")])
        answer = get(f"AphiaRecordsByMatchNames?{query}") or [[] for _ in batch]
        for name, records in zip(batch, answer):
            exact = [r for r in records or [] if r.get("match_type") == "exact" and r.get("scientificname") == name]
            record = exact[0] if exact else None
            known[name] = None if record is None else {
                k: record.get(k) for k in ("AphiaID", "valid_AphiaID", "status", "isMarine", "isBrackish",
                                           "isFreshwater", "isTerrestrial")}
        if (start // BATCH) % 20 == 0:
            path.write_text(json.dumps(known))
            log(f"  matched {start + len(batch):,} / {len(todo):,}")
    CACHE.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(known))
    return known


def body_length_cm(aphia_id: int) -> float | None:
    path = CACHE / "attributes" / f"{aphia_id}.json"
    if path.exists():
        attributes = json.loads(path.read_text())
    else:
        attributes = get(f"AphiaAttributesByAphiaID/{aphia_id}?include_inherited=false") or []
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(attributes))
    best = None
    for attribute in attributes:
        if attribute.get("measurementType") != "Body size":
            continue
        try:
            value = float(attribute.get("measurementValue"))
        except (TypeError, ValueError):
            continue
        unit, kind = None, None
        stack = list(attribute.get("children") or [])
        while stack:
            child = stack.pop()
            if child.get("measurementType") == "Unit":
                unit = child.get("measurementValue")
            elif child.get("measurementType") == "Type":
                kind = child.get("measurementValue")
            stack += child.get("children") or []
        if kind not in (None, "maximum") or unit not in ("cm", "mm", "m"):
            continue
        cm = value * {"cm": 1, "mm": 0.1, "m": 100}[unit]
        if cm > 0 and (best is None or cm > best):
            best = cm
    return best


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("--fetch-only", action="store_true")
    parser.add_argument("--min-observations", type=int, default=100, help="for body sizes")
    parser.add_argument("--cached-only", action="store_true", help="only body sizes already fetched")
    args = parser.parse_args()

    db = sqlite3.connect(args.catalog)
    rows = db.execute(f"""
        SELECT t.id, t.scientific_name, tt.habitats, tt.lifestyle, tt.length_cm, tt.sources,
               t.phylum, t.observation_count
        FROM taxon t LEFT JOIN taxon_trait tt ON tt.taxon_id = t.id
        WHERE t.rank = 'species' AND coalesce(t.domestic, 0) = 0
          AND t.iconic_group NOT IN ({','.join('?' * len(SKIPPED_GROUPS))})
          AND (tt.habitats IS NULL OR tt.length_cm IS NULL)""", SKIPPED_GROUPS).fetchall()
    log(f"{len(rows):,} species without habitat or length")
    matches = match([r[1] for r in rows])
    aquatic = {name: m for name, m in matches.items()
               if m and (m["isMarine"] or m["isBrackish"] or m["isFreshwater"])}
    log(f"{sum(1 for m in matches.values() if m):,} in WoRMS, {len(aquatic):,} aquatic")
    wanted = {}
    for tid, name, _, _, length, _, phylum, observations in sorted(rows, key=lambda r: -r[7]):
        record = aquatic.get(name)
        if record and length is None and phylum not in COLONIAL_PHYLA and observations >= args.min_observations:
            aphia_id = record["valid_AphiaID"] or record["AphiaID"]
            if not args.cached_only or (CACHE / "attributes" / f"{aphia_id}.json").exists():
                wanted[tid] = aphia_id
    log(f"Body sizes of {len(wanted):,} species")
    lengths = {}
    with ThreadPoolExecutor(WORKERS) as pool:
        for index, (tid, cm) in enumerate(zip(wanted, pool.map(body_length_cm, wanted.values())), 1):
            lengths[tid] = cm
            if index % 500 == 0:
                log(f"  {index:,} / {len(wanted):,}")
    if args.fetch_only:
        return

    updates = 0
    for tid, name, habitats, lifestyle, length, sources, _, _ in rows:
        record = aquatic.get(name)
        if not record:
            continue
        values = {}
        if habitats is None:
            found = (["sea"] if record["isMarine"] else []) + (["freshwater"] if record["isFreshwater"] else [])
            if not found and record["isBrackish"]:
                found = ["coast"]
            if found:
                values["habitats"] = ",".join(found)
        if lifestyle is None and not record["isTerrestrial"]:
            values["lifestyle"] = "water"
        if length is None and lengths.get(tid):
            values["length_cm"] = round(lengths[tid], 2)
        if not values:
            continue
        names = [s for s in (sources or "").split(",") if s]
        values["sources"] = ",".join(names + ([] if "WoRMS" in names else ["WoRMS"]))
        db.execute("INSERT OR IGNORE INTO taxon_trait (taxon_id) VALUES (?)", (tid,))
        db.execute(f"UPDATE taxon_trait SET {', '.join(f'{k} = ?' for k in values)} WHERE taxon_id = ?",
                   (*values.values(), tid))
        updates += 1
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('worms', ?)", (time.strftime("%Y-%m-%d"),))
    db.commit()
    db.execute("VACUUM")
    log(f"WoRMS facts for {updates:,} species")


if __name__ == "__main__":
    main()
