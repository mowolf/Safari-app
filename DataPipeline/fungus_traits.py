#!/usr/bin/env python3
"""Add mushroom characteristics to the plant catalog from the "mycomorphbox" of English
Wikipedia articles (CC BY-SA 4.0; facts, not text).

    python3 DataPipeline/fungus_traits.py AnimalGuide/Resources/PlantGuide.sqlite [--fetch-only]

The mycomorphbox ("Mycological characteristics") is a structured infobox with fixed values:
hymenium type (gills, pores, teeth …), cap shape, hymenium attachment, stipe (ring, volva …),
spore print colour, ecological type and edibility. The script reads the wikitext of every
fungus and lichen in the catalog with an English article (`taxon_wiki`), most observed
first, through `index.php?action=raw` (≤ 1 request/s; the wikitext is cached in
`.cache/wikipedia_raw/`), and writes the values it knows into `plant_trait`
(see `plant_traits.py`). Values outside the template's vocabulary are dropped.

Edibility is shown with a safety note and is never advice to eat a mushroom.
"""

import argparse
import json
import re
import sqlite3
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
from pathlib import Path

import mwparserfromhell

from build_links import USER_AGENT, log
from plant_traits import clear_source, drop_empty_rows, set_sources

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "wikipedia_raw"
RAW = "https://en.wikipedia.org/w/index.php"
SOURCE = "wikipedia_mycomorphbox"

# column -> (template parameters, value -> stored keyword)
FIELDS = {
    "hymenium": (("hymeniumType",), {
        "gills": "gills", "gill": "gills", "pores": "pores", "pore": "pores", "smooth": "smooth",
        "gleba": "gleba", "ridges": "ridges", "ridge": "ridges", "teeth": "teeth"}),
    "cap": (("capShape",), {v: v for v in (
        "campanulate", "conical", "convex", "depressed", "flat", "infundibuliform", "offset", "ovate",
        "umbilicate", "umbonate")} | {"no": "none"}),
    "attachment": (("whichGills",), {v: v for v in (
        "adnate", "adnexed", "decurrent", "emarginate", "free", "seceding", "sinuate", "subdecurrent")}),
    "stipe": (("stipeCharacter",), {
        "bare": "bare", "ring": "ring", "volva": "volva", "ring and volva": "ring,volva",
        "cortina": "cortina", "na": "none"}),
    "spore_print": (("sporePrintColor",), {v: v for v in (
        "black", "white", "olive", "olive-brown", "brown", "yellow", "pink", "tan", "salmon", "ochre",
        "cream", "buff", "blackish-brown", "reddish-brown", "pinkish-brown", "green", "yellow-orange",
        "purple", "purple-black", "purple-brown", "yellow-brown")}),
    "ecology": (("ecologicalType",), {
        "mycorrhizal": "mycorrhizal", "parasitic": "parasitic", "saprotrophic": "saprotrophic",
        "saprophytic": "saprotrophic"}),
    "edibility": (("howEdible",), {
        "choice": "choice", "edible": "edible", "unpalatable": "unpalatable", "inedible": "inedible",
        "too hard to eat": "inedible", "poisonous": "poisonous", "deadly": "deadly",
        "psychoactive": "psychoactive", "hallucinogenic": "psychoactive", "caution": "caution",
        "not recommended": "caution", "allergenic": "allergenic", "unknown": "unknown"}),
}

_last_request = 0.0


def fetch_raw(title: str) -> str | None:
    """The page's wikitext (following one redirect), None if it does not exist."""
    global _last_request
    for _ in range(2):
        url = f"{RAW}?{urllib.parse.urlencode({'title': title, 'action': 'raw'})}"
        text = None
        for attempt in range(6):
            time.sleep(max(0.0, _last_request + 1.0 - time.monotonic()))
            _last_request = time.monotonic()
            try:
                request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
                with urllib.request.urlopen(request, timeout=60) as response:
                    text = response.read().decode("utf-8")
                break
            except urllib.error.HTTPError as error:
                if error.code == 404:
                    return None
                wait = 60 if error.code == 429 else 5 * (attempt + 1)
                log(f"  HTTP {error.code} for {title}, retrying in {wait} s")
                time.sleep(wait)
            except (urllib.error.URLError, OSError) as error:
                log(f"  {error} for {title}, retrying")
                time.sleep(5 * (attempt + 1))
        else:
            raise RuntimeError(f"Wikipedia keeps failing: {title}")
        redirect = re.match(r"\s*#redirect\s*\[\[([^\]|#]+)", text, re.IGNORECASE)
        if not redirect:
            return text
        title = redirect.group(1).strip()
    return None


def wikitext(taxon_id: int, title: str) -> str | None:
    path = CACHE / f"{taxon_id}.json"
    if path.exists():
        cached = json.loads(path.read_text())
        if cached["title"] == title:
            return cached["text"]
    text = fetch_raw(title)
    CACHE.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"title": title, "text": text}))
    return text


def mycomorphbox(text: str) -> dict[str, str]:
    """Column -> comma-separated keywords from the article's first mycomorphbox."""
    if not text or "mycomorphbox" not in text.lower():
        return {}
    for template in mwparserfromhell.parse(text).filter_templates(recursive=True):
        if template.name.strip().lower() != "mycomorphbox":
            continue
        result = {}
        for column, (parameters, vocabulary) in FIELDS.items():
            values = []
            for base in parameters:
                for suffix in ("", "2", "3"):
                    if not template.has(base + suffix):
                        continue
                    raw = template.get(base + suffix).value.strip_code().strip().lower()
                    keyword = vocabulary.get(raw)
                    for value in (keyword or "").split(","):
                        if value and value not in values:
                            values.append(value)
            if values:
                result[column] = ",".join(values)
        return result
    return {}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--fetch-only", action="store_true", help="fill the cache, don't write the catalog")
    parser.add_argument("--cached-only", action="store_true", help="use only cached wikitext, don't fetch")
    args = parser.parse_args()

    db = sqlite3.connect(args.database)
    taxa = db.execute("""
        SELECT t.id, w.title FROM taxon t JOIN taxon_wiki w ON w.taxon_id = t.id AND w.language = 'en'
        WHERE t.iconic_group IN ('Fungi', 'Lichens') ORDER BY t.observation_count DESC""").fetchall()
    log(f"{len(taxa):,} fungi and lichens with an English article")
    found = {}
    for index, (taxon_id, title) in enumerate(taxa):
        if args.cached_only and not (CACHE / f"{taxon_id}.json").exists():
            continue
        values = mycomorphbox(wikitext(taxon_id, title) or "")
        if values:
            found[taxon_id] = values
        if index % 250 == 0 and not args.cached_only:
            log(f"  {index:,} / {len(taxa):,}, {len(found):,} with a mycomorphbox")
    if args.fetch_only:
        return

    clear_source(db, SOURCE, list(FIELDS))
    counts = Counter()
    for taxon_id, values in found.items():
        db.execute("INSERT OR IGNORE INTO plant_trait (taxon_id) VALUES (?)", (taxon_id,))
        db.execute(f"UPDATE plant_trait SET {', '.join(f'{c} = ?' for c in values)} WHERE taxon_id = ?",
                   (*values.values(), taxon_id))
        set_sources(db, taxon_id, SOURCE)
        counts.update(values.keys())
    drop_empty_rows(db)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('fungus_traits', 'English Wikipedia mycomorphbox, CC BY-SA 4.0')")
    db.commit()
    db.execute("VACUUM")
    log(f"Mycomorphbox values for {len(found):,} taxa: {dict(counts)}")


if __name__ == "__main__":
    main()
