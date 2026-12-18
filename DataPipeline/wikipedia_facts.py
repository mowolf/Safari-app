#!/usr/bin/env python3
"""
Facts read from English Wikipedia articles by an AI reader (see WIKIPEDIA_FACTS.md).

  python3 wikipedia_facts.py download                # fetch all English articles (50 per request)
  python3 wikipedia_facts.py prepare --count 200     # pick animals, download articles, write batches
  python3 wikipedia_facts.py check out_01.jsonl ...  # report problems without merging
  python3 wikipedia_facts.py merge out_01.jsonl ...  # add valid records to wikipedia_facts/

build_traits.py reads wikipedia_facts/.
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
DATASET = HERE / "wikipedia_facts"   # facts_00.jsonl … facts_19.jsonl, by taxon id modulo 20
SHARDS = 20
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
    records = {}
    for path in sorted(DATASET.glob("facts_*.jsonl")):
        for line in path.read_text().splitlines():
            if line.strip():
                record = json.loads(line)
                records[record["taxon_id"]] = record
    return records


def write_dataset(dataset: dict[int, dict]) -> None:
    DATASET.mkdir(exist_ok=True)
    shards: dict[int, list[str]] = {n: [] for n in range(SHARDS)}
    for tid in sorted(dataset):
        shards[tid % SHARDS].append(json.dumps(dataset[tid], ensure_ascii=False, sort_keys=True) + "\n")
    for n, lines in shards.items():
        (DATASET / f"facts_{n:02d}.jsonl").write_text("".join(lines))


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


# Templates kept as text when turning wikitext into plain text (everything else is dropped).
RANGE_WORDS = {"-", "–", "to", "and", "or", "by", "x", "×", "+/-", "±"}


def convert_template(t) -> str:
    """{{convert|10|cm|in}} → "10 cm", {{convert|2|-|3|in|cm}} → "2–3 in"."""
    params = [str(p.value).strip() for p in t.params if not p.showkey]
    if len(params) >= 2:
        params[1] = params[1].replace("(-)", "")  # "to(-)" hides the repeated unit, same range
    if len(params) >= 4 and params[1] in RANGE_WORDS:
        dash = "–" if params[1] in ("-", "–") else f" {params[1]} "
        return f"{params[0]}{dash}{params[2]} {params[3]}"
    if len(params) >= 2:
        return f"{params[0]} {params[1]}"
    return params[0] if params else ""


def wikitext_to_plain(wikitext: str) -> str:
    import mwparserfromhell
    wikitext = re.sub(r"<ref[^>/]*/>", "", wikitext)
    wikitext = re.sub(r"<ref[^>]*>.*?</ref>", "", wikitext, flags=re.S)
    wikitext = re.sub(r"<!--.*?-->", "", wikitext, flags=re.S)
    for _ in range(3):  # tables, innermost first
        wikitext = re.sub(r"\{\|(?:(?!\{\|).)*?\|\}", "", wikitext, flags=re.S)
    code = mwparserfromhell.parse(wikitext)
    for t in code.filter_templates(recursive=False):
        name = str(t.name).strip().lower()
        try:
            if name in ("convert", "cvt"):
                code.replace(t, convert_template(t))
            elif name.startswith("lang") or name in ("nowrap", "nobr", "small", "em", "lang-la", "transl", "linktext"):
                params = [p for p in t.params if not p.showkey]
                code.replace(t, str(params[-1].value) if params else "")
            elif name in ("nbsp", "snd", "spaced ndash"):
                code.replace(t, " – " if name != "nbsp" else " ")
            elif name in ("frac",):
                params = [str(p.value) for p in t.params]
                code.replace(t, "/".join(params))
            elif name in ("sic", "not a typo", "as written"):
                params = [p for p in t.params if not p.showkey]
                code.replace(t, str(params[0].value) if params else "")
            elif name in ("taxon italics", "taxonomy italics", "species", "genus", "noitalic"):
                params = [p for p in t.params if not p.showkey]
                code.replace(t, str(params[0].value) if params else "")
            else:
                code.remove(t)
        except ValueError:
            pass
    for heading in code.filter_headings(recursive=False):
        title = heading.title.strip_code().strip()
        try:
            code.replace(heading, f"\nHEADING{heading.level}\u2063{title}\u2063\n")
        except ValueError:
            pass
    text = code.strip_code(normalize=True, collapse=True)
    text = re.sub(r"HEADING(\d)\u2063(.*?)\u2063", lambda m: f"{'=' * int(m.group(1))} {m.group(2).strip()} "
                  f"{'=' * int(m.group(1))}", text)
    text = re.sub(r"(?m)^\s*(thumb|upright|left|right)\|.*$", "", text)
    text = re.sub(r"\[\[(File|Image|Category):[^\]]*\]\]", "", text)
    text = re.sub(r"[ \t]+", " ", text)
    text = re.sub(r" ([,.;:])", r"\1", text)
    text = re.sub(r"\(\s*[,;]?\s*\)", "", text)
    return strip_sections(re.sub(r"\n{3,}", "\n\n", text)).strip()


def download(args) -> None:
    """All English articles of catalog taxa, 50 per request, as plain text. Writes
    .cache/wikipedia_articles/<id>.json for articles of at least --min-words words and
    an index of every article's length."""
    con = sqlite3.connect(args.database)
    rows = con.execute("""
        SELECT t.id, w.title FROM taxon t JOIN taxon_wiki w ON w.taxon_id = t.id AND w.language = 'en'
        ORDER BY t.observation_count DESC""").fetchall()
    articles = args.cache / "wikipedia_articles"
    articles.mkdir(parents=True, exist_ok=True)
    index_path = args.cache / "wikipedia_index.jsonl"
    index = {r["taxon_id"]: r for r in map(json.loads, index_path.read_text().splitlines())} if index_path.exists() else {}
    for path in articles.glob("*.json"):  # articles fetched before the index existed
        tid = int(path.stem)
        if tid not in index:
            meta = json.loads(path.read_text())
            index[tid] = {"taxon_id": tid, "title": meta["title"], "revision": meta["revision"],
                          "words": len(meta["text"].split())}
    todo = [(tid, title) for tid, title in rows if tid not in index]
    log(f"{len(rows)} English articles, {len(index)} done, {len(todo)} to fetch")
    out = open(index_path, "a")
    for start in range(0, len(todo), 50):
        chunk = todo[start:start + 50]
        params = {"action": "query", "prop": "revisions", "rvprop": "content|ids", "rvslots": "main",
                  "redirects": "1", "format": "json", "formatversion": "2",
                  "titles": "|".join(title for _, title in chunk)}
        request = urllib.request.Request("https://en.wikipedia.org/w/api.php",
                                         data=urllib.parse.urlencode(params).encode(),
                                         headers={"User-Agent": USER_AGENT})
        for attempt in range(30):
            try:
                with urllib.request.urlopen(request, timeout=120) as response:
                    query = json.load(response).get("query", {})
                break
            except urllib.error.HTTPError as error:
                wait = int(error.headers.get("Retry-After") or 0) + 2 if error.code == 429 else 10 * (attempt + 1)
                time.sleep(min(wait, 120))
            except (urllib.error.URLError, OSError, json.JSONDecodeError):
                time.sleep(10 * (attempt + 1))
        else:
            log("  giving up for now (keeps failing)")
            break
        mapping = {n["from"]: n["to"] for key in ("normalized", "redirects") for n in query.get(key, [])}
        pages = {p["title"]: p for p in query.get("pages", [])}
        for tid, title in chunk:
            final = mapping.get(mapping.get(title, title), mapping.get(title, title))
            page = pages.get(final)
            entry = {"taxon_id": tid, "title": final, "revision": None, "words": 0}
            if page and not page.get("missing") and page.get("revisions"):
                revision = page["revisions"][0]
                try:
                    text = wikitext_to_plain(revision["slots"]["main"]["content"])
                except Exception as error:  # noqa: BLE001
                    log(f"  {final}: {error}")
                    text = ""
                entry.update(revision=revision["revid"], words=len(text.split()))
                if entry["words"] >= args.min_words and not (articles / f"{tid}.json").exists():
                    (articles / f"{tid}.json").write_text(json.dumps(
                        {"title": final, "revision": revision["revid"], "text": text}))
            index[tid] = entry
            out.write(json.dumps(entry) + "\n")
        out.flush()
        if (start // 50) % 20 == 0:
            long = sum(1 for e in index.values() if e["words"] >= args.min_words)
            log(f"  {len(index)}/{len(rows)} checked, {long} with at least {args.min_words} words")
        time.sleep(1)
    log(f"done: {sum(1 for e in index.values() if e['words'] >= args.min_words)} articles with at least "
        f"{args.min_words} words")


def pending_ids(waves: Path) -> set[int]:
    """Animals in waves that are prepared but not merged yet."""
    ids = set()
    for wave in waves.glob("*"):
        if wave.is_dir() and not (wave / "merged").exists():
            for path in wave.glob("batch_*.json"):
                ids |= {e["taxon_id"] for e in json.loads(path.read_text())}
    return ids


def prepare(args) -> None:
    """Writes the next wave: batches of downloaded articles (most observed animals first), at most --batch animals and --batch-words words each."""
    con = sqlite3.connect(args.database)
    articles = args.cache / "wikipedia_articles"
    waves = args.cache / "waves"
    wave = waves / args.wave
    if wave.exists():
        sys.exit(f"{wave} exists already")
    skip = set(load_dataset()) | pending_ids(waves)
    if args.scope:
        # Top N animals of every region of a kind ("continent=1000,country=500"), ordered by their best
        # relative rank in any of those regions, so each region's most observed animals come first.
        best: dict[int, float] = {}
        for part in args.scope.split(","):
            kind, n = part.split("=")
            n = int(n)
            for (key,) in con.execute("SELECT key FROM region WHERE kind = ?", (kind,)).fetchall():
                ids = con.execute("""SELECT taxon_id FROM region_taxon WHERE region_key = ?
                                     ORDER BY observation_count DESC LIMIT ?""", (key, n)).fetchall()
                for rank, (tid,) in enumerate(ids):
                    best[tid] = min(best.get(tid, 1.0), rank / n)
        order = sorted(best, key=lambda t: best[t])
        info = {r[0]: r for r in con.execute("SELECT id, scientific_name, common_name, iconic_group FROM taxon")}
        rows = [info[t] for t in order if t in info]
    elif args.region:
        # The region's top --count animals; those already done or without an article are skipped, not replaced.
        rows = con.execute("""
            SELECT t.id, t.scientific_name, t.common_name, t.iconic_group
            FROM region_taxon rt
            JOIN region r ON r.key = rt.region_key AND r.id = ?
            JOIN taxon t ON t.id = rt.taxon_id
            ORDER BY rt.observation_count DESC LIMIT ?""", (args.region, args.count)).fetchall()
        if not rows:
            sys.exit(f"no animals for region {args.region}")
    else:
        rows = con.execute("""
            SELECT t.id, t.scientific_name, t.common_name, t.iconic_group
            FROM taxon t
            JOIN taxon_wiki w ON w.taxon_id = t.id AND w.language = 'en'
            ORDER BY t.observation_count DESC""").fetchall()
    groups = set(args.groups.split(",")) if args.groups else None
    # Ranks count animals with a downloaded article, done or not: --top 10000 means the 10,000 most
    # observed of those, --per-group 1000 the 1,000 most observed of every iconic group.
    rank, group_rank = 0, {}
    entries = []
    for tid, name, common, group in rows:
        if len(entries) >= args.count:
            break
        if groups and group not in groups:
            continue
        path = articles / f"{tid}.json"
        if not path.exists():
            continue
        rank += 1
        group_rank[group] = group_rank.get(group, 0) + 1
        if (args.top and rank > args.top) or (args.per_group and group_rank[group] > args.per_group):
            continue
        if tid in skip:
            continue
        meta = json.loads(path.read_text())
        text_path = articles / f"{tid}.txt"
        text_path.write_text(meta["text"].replace("\u00a0", " ").replace("\u2009", " "))
        entries.append({"taxon_id": tid, "name": name, "common_name": common, "group": group,
                        "article": {"language": "en", "title": meta["title"], "revision": meta["revision"]},
                        "text_file": str(text_path), "words": len(meta["text"].split())})
    wave.mkdir(parents=True)
    batches, current = [], []
    for entry in entries:
        if current and (len(current) >= args.batch or sum(e["words"] for e in current) + entry["words"] > args.batch_words):
            batches.append(current)
            current = []
        current.append(entry)
    if current:
        batches.append(current)
    for n, batch in enumerate(batches, 1):
        (wave / f"batch_{n:03d}.json").write_text(json.dumps(batch, indent=1, ensure_ascii=False))
    log(f"{wave.name}: {len(entries)} animals in {len(batches)} batches, {sum(e['words'] for e in entries):,} words")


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
        write_dataset(dataset)
        log(f"{DATASET.name}/: {len(dataset)} animals")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--database", type=Path, default=DATABASE)
    p.add_argument("--cache", type=Path, default=HERE / ".cache")
    sub = p.add_subparsers(dest="command", required=True)
    pd = sub.add_parser("download")
    pd.add_argument("--min-words", type=int, default=150, help="Keep articles of at least this many words")
    pp = sub.add_parser("prepare")
    pp.add_argument("wave", help="Name of the wave (folder in .cache/waves)")
    pp.add_argument("--count", type=int, default=500)
    pp.add_argument("--scope", help='Top animals of every region of a kind, e.g. "continent=1000,country=500"')
    pp.add_argument("--region", help="Order by observations in this region (e.g. country:TH, continent:asia) and take its top --count animals")
    pp.add_argument("--groups", help="Only these iconic groups, e.g. Insecta,Arachnida,Mollusca,OtherAnimalia")
    pp.add_argument("--top", type=int, help="Only the N most observed animals with an article")
    pp.add_argument("--per-group", type=int, help="Only the N most observed animals with an article of every iconic group")
    pp.add_argument("--batch", type=int, default=12, help="At most this many animals per batch")
    pp.add_argument("--batch-words", type=int, default=15000, help="At most this many words per batch")
    for name in ("check", "merge"):
        sub.add_parser(name).add_argument("files", type=Path, nargs="+")
    args = p.parse_args()
    if args.command == "prepare":
        prepare(args)
    elif args.command == "download":
        download(args)
    else:
        check(args, merge=args.command == "merge")


if __name__ == "__main__":
    sys.exit(main())
