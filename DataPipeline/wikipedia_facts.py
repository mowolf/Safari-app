#!/usr/bin/env python3
"""
Facts read from English Wikipedia articles by an AI reader (see WIKIPEDIA_FACTS.md).

  python3 wikipedia_facts.py prepare --count 200     # pick animals, download articles, write batches
  python3 wikipedia_facts.py check out_01.jsonl ...  # report problems without merging
  python3 wikipedia_facts.py merge out_01.jsonl ...  # add valid records to wikipedia_facts.jsonl

build_traits.py reads wikipedia_facts.jsonl.
"""
from __future__ import annotations

import argparse
import json
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
DATASET = HERE / "wikipedia_facts.jsonl"
DATABASE = HERE.parent / "AnimalGuide" / "Resources" / "AnimalGuide.sqlite"
USER_AGENT = "AnimalGuideDataPipeline/1.0 (offline field guide; open-data build script)"

DROPPED_SECTIONS = {"references", "external links", "see also", "further reading", "notes", "bibliography",
                    "sources", "citations", "footnotes", "gallery", "notes and references", "cited sources",
                    "literature cited", "works cited"}

# Allowed values (WIKIPEDIA_FACTS.md).
CODES = {
    "colors": {"black", "white", "grey", "brown", "orange", "red", "yellow", "green", "blue", "purple", "pink"},
    "patterns": {"spots", "stripes", "bands", "mottled", "iridescent"},
    "habitats": {"forest", "woodland", "shrubland", "grassland", "desert", "rock", "wetland", "freshwater", "coast",
                 "sea", "reef", "urban"},
    "lifestyle": {"ground", "trees", "water", "air", "underground"},
    "activity": {"day", "twilight", "night"},
    "diet": {"invertebrates", "vertebrates", "fish", "carrion", "fruit", "seeds", "nectar", "plants", "plankton",
             "fungi", "detritus", "blood", "omnivore"},
    "danger": {"venomous", "stings", "bites", "poisonous"},
}
CODES["larval_diet"] = CODES["diet"]
CHOICES = {
    "sex_size": {"male_larger", "female_larger", "similar"},
    "sex_looks": {"different", "similar"},
    "social": {"solitary", "pairs", "groups", "colonies"},
    "migration": {"sedentary", "partial", "migratory"},
    "life_cycle": {"complete", "incomplete", "direct"},
    "birth": {"eggs", "live", "larvae"},
    "parental_care": {"none", "female", "male", "both", "cooperative"},
}
# Ranges [min, max] and their plausible bounds.
RANGES = {
    "length_cm": (0.01, 3500), "wingspan_cm": (0.1, 400), "mass_g": (0.0001, 2e8), "group_size": (1, 1e8),
    "young": (1, 1e7), "broods_per_year": (0.1, 30), "incubation_d": (0.1, 1000), "gestation_d": (1, 800),
    "development_d": (1, 3000), "maturity_d": (1, 60000), "lifespan_typical_y": (0.005, 300),
    "adult_lifespan_d": (0.01, 40000),
}
NUMBERS = {"lifespan_max_y": (0.005, 500)}
FLAGS = {"hibernates"}
NOTE_KINDS = {"sexes", "defence", "behaviour", "notable"}
NO_EVIDENCE_NEEDED = set()


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def load_dataset() -> dict[int, dict]:
    if not DATASET.exists():
        return {}
    return {r["taxon_id"]: r for r in map(json.loads, DATASET.read_text().splitlines()) if r}


# ---------------------------------------------------------------------------
# prepare

def fetch_article(title: str) -> tuple[str, str, int] | None:
    """(title, plain text, revision id) of an English article, following redirects."""
    params = {"action": "query", "prop": "extracts|revisions", "explaintext": "1", "exsectionformat": "wiki",
              "rvprop": "ids", "redirects": "1", "format": "json", "formatversion": "2", "titles": title}
    request = urllib.request.Request("https://en.wikipedia.org/w/api.php?" + urllib.parse.urlencode(params),
                                     headers={"User-Agent": USER_AGENT})
    for attempt in range(6):
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                page = json.load(response)["query"]["pages"][0]
            break
        except (urllib.error.URLError, OSError, KeyError, json.JSONDecodeError) as error:
            if attempt == 5:
                log(f"  {title}: {error}")
                return None
            time.sleep(5 * (attempt + 1))
    if page.get("missing") or not page.get("extract"):
        return None
    return page["title"], strip_sections(page["extract"]), page["revisions"][0]["revid"]


def strip_sections(text: str) -> str:
    """Drops references, links and similar sections (and their subsections)."""
    out, skipping = [], None
    for line in text.split("\n"):
        m = re.fullmatch(r"\s*(={2,6})\s*(.+?)\s*\1\s*", line)
        if m:
            level = len(m.group(1))
            if skipping is None or level <= skipping:
                skipping = level if m.group(2).lower() in DROPPED_SECTIONS else None
        if skipping is None:
            out.append(line)
    return re.sub(r"\n{3,}", "\n\n", "\n".join(out)).strip()


def prepare(args) -> None:
    con = sqlite3.connect(args.database)
    done = set(load_dataset())
    rows = con.execute("""
        SELECT t.id, t.scientific_name, t.common_name, t.iconic_group, w.title
        FROM taxon t
        JOIN taxon_wiki w ON w.taxon_id = t.id AND w.language = 'en'
        LEFT JOIN taxon_trait tt ON tt.taxon_id = t.id
        ORDER BY (tt.diet IS NULL) DESC, t.observation_count DESC""").fetchall()
    chosen = [r for r in rows if r[0] not in done][:args.count]
    articles = args.cache / "wikipedia_articles"
    batches = args.cache / "wikipedia_batches"
    articles.mkdir(parents=True, exist_ok=True)
    batches.mkdir(parents=True, exist_ok=True)
    for old in batches.glob("batch_*.json"):
        old.unlink()
    entries = []
    for n, (tid, name, common, group, title) in enumerate(chosen, 1):
        path = articles / f"{tid}.json"
        if not path.exists():
            found = fetch_article(title)
            time.sleep(0.2)
            if not found:
                continue
            path.write_text(json.dumps({"title": found[0], "revision": found[2], "text": found[1]}))
        meta = json.loads(path.read_text())
        text_path = articles / f"{tid}.txt"
        text_path.write_text(meta["text"])
        entries.append({"taxon_id": tid, "name": name, "common_name": common, "group": group,
                        "article": {"language": "en", "title": meta["title"], "revision": meta["revision"]},
                        "text_file": str(text_path), "words": len(meta["text"].split())})
        if n % 50 == 0:
            log(f"  {n}/{len(chosen)} articles")
    for i in range(0, len(entries), args.batch):
        (batches / f"batch_{i // args.batch + 1:02d}.json").write_text(
            json.dumps(entries[i:i + args.batch], indent=1, ensure_ascii=False))
    log(f"{len(entries)} animals in {(len(entries) + args.batch - 1) // args.batch} batches in {batches}; "
        f"{sum(e['words'] for e in entries):,} words")


# ---------------------------------------------------------------------------
# check / merge

def problems(record: dict) -> list[str]:
    out = []
    if not isinstance(record.get("taxon_id"), int):
        return ["no taxon_id"]
    facts, evidence = record.get("facts"), record.get("evidence") or {}
    if not isinstance(facts, dict):
        return ["facts is not an object"]
    for field, value in facts.items():
        if field in CODES:
            if not isinstance(value, list) or not value or any(v not in CODES[field] for v in value):
                out.append(f"{field}: unknown codes {value}")
        elif field in CHOICES:
            if value not in CHOICES[field]:
                out.append(f"{field}: unknown value {value}")
        elif field in RANGES:
            low, high = RANGES[field]
            if (not isinstance(value, list) or len(value) != 2 or not all(isinstance(v, (int, float)) for v in value)
                    or value[0] > value[1] or value[0] < low or value[1] > high):
                out.append(f"{field}: bad range {value}")
        elif field in NUMBERS:
            low, high = NUMBERS[field]
            if not isinstance(value, (int, float)) or not low <= value <= high:
                out.append(f"{field}: bad number {value}")
        elif field in FLAGS:
            if value is not True:
                out.append(f"{field}: must be true")
        else:
            out.append(f"unknown field {field}")
        quotes = evidence.get(field)
        quotes = [quotes] if isinstance(quotes, str) else quotes
        if field not in NO_EVIDENCE_NEEDED and (not isinstance(quotes, list) or not quotes or len(quotes) > 3
                                                or not all(isinstance(q, str) and q.strip() for q in quotes)):
            out.append(f"{field}: no evidence")
        elif any(len(q.split()) > 25 for q in quotes):
            out.append(f"{field}: evidence quote longer than 20 words")
    notes = record.get("notes") or {}
    en, de = notes.get("en") or [], notes.get("de") or []
    if len(en) != len(de):
        out.append("notes: English and German differ in number")
    for language, items in (("en", en), ("de", de)):
        if len(items) > 4:
            out.append(f"notes {language}: more than 4")
        for item in items:
            if item.get("kind") not in NOTE_KINDS or not isinstance(item.get("text"), str):
                out.append(f"notes {language}: bad note {item}")
            elif len(item["text"]) > 170:
                out.append(f"notes {language}: too long ({len(item['text'])} characters)")
    if [i.get("kind") for i in en] != [i.get("kind") for i in de]:
        out.append("notes: kinds differ between languages")
    return out


def evidence_in_article(record: dict, articles: Path) -> list[str]:
    """Evidence quotes that are not in the article (whitespace and case ignored)."""
    path = articles / f"{record['taxon_id']}.txt"
    if not path.exists():
        return []
    squash = lambda s: re.sub(r"[\W_]+", " ", s).lower().strip()  # noqa: E731
    text = squash(path.read_text())
    missing = []
    for field, quotes in (record.get("evidence") or {}).items():
        quotes = [quotes] if isinstance(quotes, str) else quotes if isinstance(quotes, list) else []
        if any(isinstance(q, str) and squash(q) not in text for q in quotes):
            missing.append(field)
    return missing


def read_records(paths: list[Path]) -> list[dict]:
    records = []
    for path in paths:
        for n, line in enumerate(path.read_text().splitlines(), 1):
            if line.strip():
                try:
                    records.append(json.loads(line))
                except json.JSONDecodeError as error:
                    log(f"{path.name}:{n}: not JSON ({error})")
    return records


def check(args, merge: bool) -> None:
    articles = args.cache / "wikipedia_articles"
    records = read_records(args.files)
    valid, rejected, fields_dropped = [], 0, 0
    for record in records:
        issues = problems(record)
        # A field whose evidence isn't in the article is dropped, not the whole record.
        missing = evidence_in_article(record, articles)
        for field in missing:
            if field in (record.get("facts") or {}):
                record["facts"].pop(field)
                fields_dropped += 1
            record["evidence"].pop(field, None)
        fatal = [i for i in issues if i.split(":")[0] not in missing]
        if fatal:
            rejected += 1
            log(f"{record.get('taxon_id')} {record.get('name')}: " + "; ".join(fatal))
        else:
            valid.append(record)
    log(f"{len(valid)} valid, {rejected} rejected, {fields_dropped} fields dropped (evidence not in the article)")
    if merge:
        dataset = load_dataset()
        for record in valid:
            record.setdefault("read_at", time.strftime("%Y-%m-%d"))
            dataset[record["taxon_id"]] = record
        DATASET.write_text("".join(json.dumps(dataset[k], ensure_ascii=False, sort_keys=True) + "\n"
                                   for k in sorted(dataset)))
        log(f"{DATASET.name}: {len(dataset)} animals")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--database", type=Path, default=DATABASE)
    p.add_argument("--cache", type=Path, default=HERE / ".cache")
    sub = p.add_subparsers(dest="command", required=True)
    pp = sub.add_parser("prepare")
    pp.add_argument("--count", type=int, default=200)
    pp.add_argument("--batch", type=int, default=25)
    for name in ("check", "merge"):
        sub.add_parser(name).add_argument("files", type=Path, nargs="+")
    args = p.parse_args()
    if args.command == "prepare":
        prepare(args)
    else:
        check(args, merge=args.command == "merge")


if __name__ == "__main__":
    sys.exit(main())
