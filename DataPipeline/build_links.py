#!/usr/bin/env python3
"""
Cross-reference the catalog's iNaturalist taxa with other databases through Wikidata.

The iNaturalist taxon id stays the app's only animal id (it keys the life list, sightings,
tags and every table). This step writes, for each taxon that Wikidata links to iNaturalist
(property P3151):

- `taxon_links.csv.gz` (in this folder, committed; not bundled with the app): the same species' ids in GBIF, NCBI, ITIS, IUCN, FishBase, EOL and Avibase,
  and its IUCN Red List category. A new data source is joined through one of these ids
  (or by scientific name as a fallback), so its rows land on the same animal.
- `taxon_wiki`: the exact Wikipedia article title in each catalog language, so the app opens
  the right article (in the user's language) without guessing from the scientific name.

Run after build_database.py and before build_traits.py (which reads the FishBase ids and
the Red List category from taxon_links.csv.gz). Answers are cached in .cache/wikidata/.

Usage:
  python3 build_links.py
  python3 build_links.py --refresh      # ask Wikidata again
"""
from __future__ import annotations

import argparse
import csv
import gzip
import http.client
import json
import sqlite3
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

SPARQL = "https://query.wikidata.org/sparql"
USER_AGENT = "AnimalGuideDataPipeline/1.0 (offline field guide; open-data build script)"
LANGUAGES = ("en", "de", "fr", "es", "it", "nl", "pt")

# Column → Wikidata property of an external id.
ID_PROPERTIES = {
    "gbif": "P846",
    "ncbi": "P685",
    "itis": "P815",
    "iucn": "P627",
    "fishbase": "P938",
    "eol": "P830",
    "avibase": "P2026",
}

# IUCN Red List categories (values of P141).
IUCN_STATUS = {
    "Q211005": "LC",   # least concern
    "Q719675": "NT",   # near threatened
    "Q278113": "VU",   # vulnerable
    "Q96377276": "EN", # endangered
    "Q11394": "EN",    # endangered (older item)
    "Q219127": "CR",   # critically endangered
    "Q239509": "EW",   # extinct in the wild
    "Q237350": "EX",   # extinct
    "Q3245245": "DD",  # data deficient
}

SCHEMA = """
DROP TABLE IF EXISTS taxon_link;
DROP TABLE IF EXISTS taxon_wiki;
CREATE TABLE taxon_wiki (
    taxon_id INTEGER NOT NULL,
    language TEXT NOT NULL,
    title TEXT NOT NULL,            -- Wikipedia article title in that language
    PRIMARY KEY (taxon_id, language)
) WITHOUT ROWID;
"""


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def sparql(query: str) -> list[dict]:
    body = urllib.parse.urlencode({"query": query}).encode()
    for attempt in range(20):
        request = urllib.request.Request(SPARQL, data=body, headers={
            "User-Agent": USER_AGENT, "Accept": "application/sparql-results+json",
            "Content-Type": "application/x-www-form-urlencoded"})
        started = time.monotonic()
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                rows = json.load(response)["results"]["bindings"]
            # The query service allows about 60 s of query time per minute: pause as long as
            # the query took, so a full run stays within that.
            time.sleep(time.monotonic() - started)
            return rows
        except urllib.error.HTTPError as error:
            wait = int(error.headers.get("Retry-After") or 0) if error.code == 429 else 0
            wait = max(wait, 15 * (attempt + 1))
            log(f"  SPARQL failed (HTTP {error.code}), retrying in {wait} s")
            time.sleep(wait)
        except (urllib.error.URLError, http.client.HTTPException, OSError, json.JSONDecodeError) as error:
            wait = 15 * (attempt + 1)
            log(f"  SPARQL failed ({error}), retrying in {wait} s")
            time.sleep(wait)
    raise RuntimeError("Wikidata SPARQL keeps failing")


def values(ids: list[int]) -> str:
    return " ".join(f'"{i}"' for i in ids)


def query_ids(ids: list[int]) -> list[dict]:
    optionals = "\n".join(f"OPTIONAL {{ ?item wdt:{p} ?{c} }}" for c, p in ID_PROPERTIES.items())
    return sparql(f"""
SELECT ?inat ?item ?status {' '.join('?' + c for c in ID_PROPERTIES)} WHERE {{
  VALUES ?inat {{ {values(ids)} }}
  ?item wdt:P3151 ?inat .
  OPTIONAL {{ ?item wdt:P141 ?status }}
  {optionals}
}}""")


def query_titles(ids: list[int]) -> list[dict]:
    # Filtering on the language and then the site is much faster than matching the site
    # first. simple.wikipedia.org also says "en"; those rows are dropped in main().
    languages = ", ".join(f'"{lang}"' for lang in LANGUAGES)
    return sparql(f"""
SELECT ?inat ?lang ?title ?wiki WHERE {{
  VALUES ?inat {{ {values(ids)} }}
  ?item wdt:P3151 ?inat .
  ?article schema:about ?item ; schema:inLanguage ?lang ; schema:name ?title ; schema:isPartOf ?wiki .
  FILTER(?lang IN ({languages}))
  FILTER(STRENDS(STR(?wiki), ".wikipedia.org/"))
}}""")


def value(row: dict, key: str) -> str | None:
    v = row.get(key, {}).get("value")
    if v and v.startswith("http://www.wikidata.org/entity/"):
        return v.rsplit("/", 1)[1]
    return v


def fetch_all(ids: list[int], cache: Path, batch: int, refresh: bool) -> dict[str, list[dict]]:
    """Rows per kind ("ids", "titles"), cached per batch of taxon ids."""
    cache.mkdir(parents=True, exist_ok=True)
    out: dict[str, list[dict]] = {"ids": [], "titles": []}
    batches = [ids[i:i + batch] for i in range(0, len(ids), batch)]
    for n, chunk in enumerate(batches, 1):
        key = f"{chunk[0]}-{chunk[-1]}-{len(chunk)}"
        for kind, run in (("ids", query_ids), ("titles", query_titles)):
            path = cache / f"{kind}_{key}.json"
            if path.exists() and not refresh:
                rows = json.loads(path.read_text())
            else:
                rows = run(chunk)
                path.write_text(json.dumps(rows))
            out[kind].extend(rows)
        if n % 10 == 0 or n == len(batches):
            log(f"  {n}/{len(batches)} batches")
    return out


def main() -> None:
    here = Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--database", type=Path, default=here.parent / "AnimalGuide" / "Resources" / "AnimalGuide.sqlite")
    p.add_argument("--cache-dir", type=Path, default=here / ".cache" / "wikidata")
    p.add_argument("--links", type=Path, default=here / "taxon_links.csv.gz",
                   help="Where to write the ids in other databases")
    p.add_argument("--batch", type=int, default=1500, help="iNaturalist ids per SPARQL query")
    p.add_argument("--refresh", action="store_true", help="Ignore cached Wikidata answers")
    args = p.parse_args()

    con = sqlite3.connect(args.database)
    ids = [row[0] for row in con.execute("SELECT id FROM taxon ORDER BY id")]
    log(f"{len(ids)} taxa; asking Wikidata in batches of {args.batch}")
    rows = fetch_all(ids, args.cache_dir, args.batch, args.refresh)

    # A taxon id can be on several Wikidata items (duplicates, or a species and a
    # former synonym). Keep the item with the most ids filled in.
    links: dict[int, dict] = {}
    for row in rows["ids"]:
        tid = int(value(row, "inat"))
        item = value(row, "item")
        entry = {"wikidata": item, "iucn_status": IUCN_STATUS.get(value(row, "status") or "")}
        for column in ID_PROPERTIES:
            entry[column] = value(row, column)
        current = links.get(tid)
        if current and current["wikidata"] == item:
            for k, v in entry.items():
                current[k] = current[k] or v
        elif current is None or sum(v is not None for v in entry.values()) > sum(v is not None for v in current.values()):
            links[tid] = entry

    titles: dict[tuple[int, str], str] = {}
    for row in rows["titles"]:
        if value(row, "wiki") != f"https://{value(row, 'lang')}.wikipedia.org/":
            continue
        titles.setdefault((int(value(row, "inat")), value(row, "lang")), value(row, "title"))

    columns = ["wikidata", *ID_PROPERTIES, "iucn_status"]
    # The id table is only needed by the pipeline: a compressed CSV in the repo keeps the
    # crosswalk without making the app bigger.
    with gzip.open(args.links, "wt", newline="", encoding="utf-8") as out:
        writer = csv.writer(out)
        writer.writerow(["taxon_id", *columns])
        for tid in sorted(links):
            writer.writerow([tid, *(links[tid][c] or "" for c in columns)])
    con.executescript(SCHEMA)
    con.executemany("INSERT INTO taxon_wiki VALUES (?, ?, ?)",
                    [(tid, lang, title) for (tid, lang), title in titles.items()])
    con.execute("INSERT OR REPLACE INTO meta VALUES ('links_built_at', ?)",
                (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),))
    con.commit()

    log(f"{len(links)} of {len(ids)} taxa are on Wikidata; ids written to {args.links.name}")
    for column in columns[1:]:
        log(f"  {column}: {sum(1 for e in links.values() if e[column])}")
    for lang in LANGUAGES:
        n = con.execute("SELECT count(*) FROM taxon_wiki WHERE language = ?", (lang,)).fetchone()[0]
        log(f"  Wikipedia {lang}: {n} articles")
    con.execute("VACUUM")
    con.close()


if __name__ == "__main__":
    main()
