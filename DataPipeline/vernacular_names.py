#!/usr/bin/env python3
"""Add animal names in every language iNaturalist has, and fill gaps from Wikidata.

`build_database.py` keeps the app's catalog languages (de, es, fr, it, nl, pt; English is
`taxon.common_name`). This script adds the other languages of the iNaturalist taxonomy
archive, so an animal page can show the local name (Thai in Thailand, Swahili in Kenya …),
and fills names iNaturalist lacks from Wikidata:

- classes, orders and families in every kept language (e.g. German "Laternenträger" for
  Fulgoridae, which iNaturalist only names in English);
- species in the app's UI language German.

    python3 DataPipeline/vernacular_names.py AnimalGuide/Resources/AnimalGuide.sqlite

Run it after `build_database.py` and `build_links.py` (it reads `taxon_links.csv.gz`). The names
are stored in `AnimalNames.sqlite` next to the catalog (see companions.py), with the other names
an animal goes by in English and the catalog languages ("African Lion", German "Leu") in its
`vernacular_variant` table; `--variants-only` rebuilds just that table.
Wikidata answers are cached in `.cache/wikidata/names/`.
"""

import argparse
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter
import csv
import gzip
import hashlib
import io
import json
import re
import sqlite3
import zipfile
from collections import defaultdict
from pathlib import Path

from build_links import USER_AGENT, log, sparql, values
from companions import NAMES, NAMES_TABLES, companion_path, move_in, move_out

HERE = Path(__file__).parent
DWCA = HERE / ".cache" / "inaturalist-taxonomy.dwca.zip"
LINKS = HERE / "taxon_links.csv.gz"
CACHE = HERE / ".cache" / "wikidata" / "names"

# Languages build_database.py already loads, with iNaturalist's preferred names. They are
# only filled where the catalog has no name yet.
CATALOG_LANGUAGES = {"de", "es", "fr", "it", "nl", "pt"}
# Species names from Wikidata: the UI languages besides English.
SPECIES_WIKIDATA_LANGUAGES = ("de",)

# Archive files whose rows are tagged "und" (undetermined): the language by file name.
# Dialects, codes and lexicons that are not a language are left out.
FILE_LANGUAGES = {
    "albanian": "sq", "amharic": "am", "armenian": "hy", "assamese": "as", "asturian": "ast",
    "aymara": "ay", "azerbaijani": "az", "bangla": "bn", "bengali": "bn", "bosnian": "bs",
    "burmese": "my", "cantonese": "yue", "cebuano": "ceb", "chewa": "ny", "dzongkha": "dz",
    "faroese": "fo", "fijian": "fj", "greenlandic": "kl", "guarani": "gn", "gujarati": "gu",
    "haitian-creole": "ht", "hausa": "ha", "hindi": "hi", "icelandic": "is", "igbo": "ig",
    "irish": "ga", "javanese": "jv", "khmer": "km", "kikuyu": "ki", "kinyarwanda": "rw",
    "kurdish": "ku", "kyrgyz": "ky", "lao": "lo", "laotian": "lo", "luganda": "lg",
    "malagasy": "mg", "malay": "ms", "malayalam": "ml", "maltese": "mt", "mongolian": "mn",
    "nepali": "ne", "nyanja": "ny", "nynorsk": "nn", "oromo": "om", "pashto": "ps",
    "punjabi": "pa", "quechua": "qu", "samoan": "sm", "scottish-gaelic": "gd", "sepedi": "nso",
    "shona": "sn", "somali": "so", "sotho": "st", "sundanese": "su", "swati": "ss",
    "tagalog": "tl", "tahitian": "ty", "tajik": "tg", "tamil": "ta", "tatar": "tt",
    "telugu": "te", "tibetan": "bo", "tigrinya": "ti", "tongan": "to", "tsonga": "ts",
    "tswana": "tn", "turkmen": "tk", "urdu": "ur", "uzbek": "uz", "venda": "ve", "welsh": "cy",
    "west-frisian": "fy", "xhosa": "xh", "yiddish": "yi", "yoruba": "yo", "zulu": "zu",
}
# Archive tags renamed to the script subtags iOS names ("Chinese, Simplified").
TAG_LANGUAGES = {"zh-cn": "zh-Hans", "zh": "zh-Hant", "und": None}


def taxon_id(value: str) -> int:
    return int(value.rsplit("/", 1)[-1])


def archive_names(wanted: set[int]) -> dict[tuple[int, str], str]:
    """The first name per taxon and language (iNaturalist lists names in creation order)."""
    names: dict[tuple[int, str], str] = {}
    with zipfile.ZipFile(DWCA) as archive:
        for file in archive.namelist():
            if not file.startswith("VernacularNames-"):
                continue
            stem = file.removeprefix("VernacularNames-").removesuffix(".csv")
            with archive.open(file) as raw:
                for row in csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8")):
                    tag = (row.get("language") or "").strip().lower()
                    language = TAG_LANGUAGES.get(tag, tag) if tag != "und" else FILE_LANGUAGES.get(stem)
                    if not language or language == "en":
                        break  # one language per file; English is taxon.common_name
                    if (row.get("lexicon") or "").lower().startswith("scientific"):
                        continue
                    tid = taxon_id(row["id"])
                    name = " ".join((row.get("vernacularName") or "").split())
                    if tid in wanted and name:
                        names.setdefault((tid, language), name)
    return names


# Other names per taxon and language, after the preferred one (the archive lists many for
# well-known animals; the first ones are the established ones).
VARIANT_LANGUAGES = CATALOG_LANGUAGES | {"en"}
MAX_VARIANTS = 6
NON_LATIN = re.compile(r"[^\W\d_](?<![A-Za-z\u00C0-\u024F\u1E00-\u1EFF])")


def archive_variants(wanted: set[int]) -> dict[tuple[int, str], list[str]]:
    """Every name per taxon in VARIANT_LANGUAGES, in archive order. Names in another script
    (a Gujarati name filed as English) are left out."""
    names: dict[tuple[int, str], list[str]] = defaultdict(list)
    with zipfile.ZipFile(DWCA) as archive:
        for file in archive.namelist():
            if not file.startswith("VernacularNames-"):
                continue
            with archive.open(file) as raw:
                for row in csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8")):
                    language = (row.get("language") or "").strip().lower()
                    if language not in VARIANT_LANGUAGES:
                        break  # one language per file
                    if (row.get("lexicon") or "").lower().startswith("scientific"):
                        continue
                    tid = taxon_id(row["id"])
                    name = " ".join((row.get("vernacularName") or "").split())
                    if tid in wanted and name and not NON_LATIN.search(name):
                        names[(tid, language)].append(name)
    return names


def write_variants(database: Path, names_file: Path) -> None:
    """Fills `vernacular_variant` in the names file: the archive's other names for each taxon
    and language, besides the preferred one the catalog shows."""
    connection = sqlite3.connect(names_file)
    connection.execute("ATTACH DATABASE ? AS catalog", (str(database),))
    preferred: dict[tuple[int, str], str] = {
        (tid, "en"): name for tid, name in connection.execute(
            "SELECT id, common_name FROM catalog.taxon WHERE common_name IS NOT NULL "
            "UNION ALL SELECT id, common_name FROM catalog.higher_taxon WHERE common_name IS NOT NULL")}
    preferred.update({(tid, lang): name for tid, lang, name in connection.execute(
        "SELECT taxon_id, language, name FROM vernacular_name")})
    scientific = dict(connection.execute(
        "SELECT id, scientific_name FROM catalog.taxon UNION ALL SELECT id, scientific_name FROM catalog.higher_taxon"))
    connection.execute("DETACH DATABASE catalog")

    log("Reading other names from the iNaturalist archive")
    rows = []
    for (tid, lang), names in sorted(archive_variants(set(scientific)).items()):
        main = preferred.get((tid, lang))
        if main is None:
            continue  # no name shown in this language: nothing to add to
        seen = {main.casefold(), scientific[tid].casefold()}
        kept = []
        for name in names:
            if name.casefold() not in seen:
                seen.add(name.casefold())
                kept.append(name)
        rows += [(tid, lang, position, name) for position, name in enumerate(kept[:MAX_VARIANTS])]

    connection.execute("DROP TABLE IF EXISTS vernacular_variant")
    connection.execute("""
        CREATE TABLE vernacular_variant (   -- other names of a taxon besides the preferred one
            taxon_id INTEGER NOT NULL,
            language TEXT NOT NULL,         -- "en" included (English is taxon.common_name)
            position INTEGER NOT NULL,      -- archive order: the established names first
            name TEXT NOT NULL,
            PRIMARY KEY (taxon_id, language, position)
        ) WITHOUT ROWID""")
    connection.executemany("INSERT INTO vernacular_variant VALUES (?, ?, ?, ?)", rows)
    connection.commit()
    connection.execute("VACUUM")
    connection.close()
    by_language = defaultdict(int)
    for _, lang, _, _ in rows:
        by_language[lang] += 1
    log(f"  {len(rows):,} other names: "
        + ", ".join(f"{l} {n:,}" for l, n in sorted(by_language.items(), key=lambda x: -x[1])))


def clean(name: str, scientific: str) -> str | None:
    """A Wikidata name, or None when it only repeats the scientific name."""
    name = re.sub(r"\s*\([^)]*\)$", "", " ".join(name.split()))  # "Laternenträger (Zikaden)"
    if not name or name.casefold() == scientific.casefold():
        return None
    return name


def cached_sparql(key: str, query: str) -> list[dict]:
    CACHE.mkdir(parents=True, exist_ok=True)
    path = CACHE / f"{key}-{hashlib.sha1(query.encode()).hexdigest()[:12]}.json"
    if path.exists():
        return json.loads(path.read_text())
    rows = sparql(query)
    path.write_text(json.dumps(rows))
    return rows


# Wikidata language tags mapped to the catalog's (Chinese by script).
WIKIDATA_TAGS = {"zh-hans": "zh-Hans", "zh-cn": "zh-Hans", "zh-sg": "zh-Hans",
                 "zh-hant": "zh-Hant", "zh-tw": "zh-Hant", "zh-hk": "zh-Hant"}


def wikidata_names(items: dict[int, str], scientific: dict[int, str], languages: list[str],
                   articles: bool, step: int) -> dict[tuple[int, str], str]:
    """Taxon common names (P1843), else labels (and with `articles`, Wikipedia titles) that
    are not the scientific name, for Wikidata items given by taxon id."""
    found: dict[tuple[int, str], tuple[int, str]] = {}
    by_item = defaultdict(list)
    for tid, item in items.items():
        by_item[item].append(tid)
    item_ids = sorted(by_item)
    wanted = set(languages)
    # One simple pattern per query: a UNION with a language filter times out.
    patterns = ["?item wdt:P1843 ?name .", "?item rdfs:label ?name ."]
    if articles:
        patterns.append("?article schema:about ?item ; schema:name ?name .")
    if len(wanted) == 1:
        language_filter = f'FILTER(LANG(?name) = "{next(iter(wanted))}")'
    else:
        language_filter = ""
    for start in range(0, len(item_ids), step):
        chunk = " ".join(f"wd:{q}" for q in item_ids[start:start + step])
        for rank, pattern in enumerate(patterns):
            query = f"SELECT ?item ?name WHERE {{ VALUES ?item {{ {chunk} }} {pattern} {language_filter} }}"
            for row in cached_sparql("names", query):
                tag = row["name"].get("xml:lang", "").lower()
                language = WIKIDATA_TAGS.get(tag, tag)
                text = row["name"]["value"]
                if language not in wanted or ":" in text:  # "Category:…" on Commons
                    continue
                for tid in by_item[row["item"]["value"].rsplit("/", 1)[-1]]:
                    name = clean(text, scientific[tid])
                    key = (tid, language)
                    if name and (key not in found or rank < found[key][0]):
                        found[key] = (rank, name)
        log(f"  Wikidata names: {min(start + step, len(item_ids)):,} of {len(item_ids):,} items")
    return {key: name for key, (_, name) in found.items()}


DEWIKI_INDEX = "https://de.wikipedia.org/w/index.php"
DEWIKI_CACHE = HERE / ".cache" / "dewiki_taxobox"
TAXOBOX_FIELD = re.compile(r"\|\s*Taxon(\d*)_(Name|WissName)\s*=\s*([^\n|]*)")


def wiki_plain(text: str) -> str:
    text = re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", text)  # [[a|b]] → b
    text = re.sub(r"<[^>]+>|''+", "", text)
    return " ".join(text.split())


def taxobox_names(wikitext: str) -> dict[str, str]:
    """German names by scientific name from a German Wikipedia taxobox."""
    fields: dict[str, dict[str, str]] = defaultdict(dict)
    for number, kind, value in TAXOBOX_FIELD.findall(wikitext):
        fields[number][kind] = wiki_plain(value)
    return {f["WissName"]: f["Name"] for f in fields.values()
            if f.get("WissName") and f.get("Name") and f["Name"] != f["WissName"]}


def dewiki_lead(title: str) -> str | None:
    """Lead section (with the taxobox) of a German Wikipedia article; None if it could not
    be read. Uses `action=raw`, which the edge caches serve: the API answers 429 to busy
    shared addresses."""
    DEWIKI_CACHE.mkdir(parents=True, exist_ok=True)
    path = DEWIKI_CACHE / f"{hashlib.sha1(title.encode()).hexdigest()}.txt"
    if path.exists():
        return path.read_text()
    for _ in range(3):  # follows redirects
        url = f"{DEWIKI_INDEX}?{urllib.parse.urlencode({'title': title, 'action': 'raw'})}"
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        text = None
        for attempt in range(4):
            try:
                with urllib.request.urlopen(request, timeout=60) as response:
                    text = response.read().decode("utf-8")
                break
            except urllib.error.HTTPError as error:
                if error.code == 404:
                    text = ""
                    break
                log(f"  German Wikipedia failed for {title} ({error}), retrying")
                time.sleep(10 * (attempt + 1))
            except Exception as error:  # noqa: BLE001 - retried, then skipped
                log(f"  German Wikipedia failed for {title} ({error}), retrying")
                time.sleep(10 * (attempt + 1))
        time.sleep(0.5)
        if text is None:
            return None  # not cached: the next run tries again
        if redirect := re.match(r"#(?:WEITERLEITUNG|REDIRECT)\s*\[\[([^\]|#]+)", text, re.IGNORECASE):
            title = redirect.group(1).strip()
            continue
        break
    lead = text.split("\n==", 1)[0]
    path.write_text(lead)
    return lead


def dewiki_pages(titles: list[str]) -> list[str]:
    texts = []
    for index, title in enumerate(titles, 1):
        if text := dewiki_lead(title):
            texts.append(text)
        if index % 200 == 0:
            log(f"  {index:,} of {len(titles):,} articles")
    return texts


def dewiki_taxobox_names(connection: sqlite3.Connection, missing: dict[int, tuple[str, str]],
                         per_taxon: int = 4) -> dict[int, str]:
    """German names that German Wikipedia taxoboxes give classes, orders and families.

    Many families have no German article (Fulgoridae), but the taxoboxes of their species
    name them ("Echte Laternenträger"). Reads the taxoboxes of the best-known species with a
    German article (titles from `taxon_wiki`); the most common name wins. `missing` maps
    higher taxon ids to (rank, scientific name)."""
    titles: set[str] = set()
    for rank, scientific in missing.values():
        titles.update(title for (title,) in connection.execute(f"""
            SELECT w.title FROM taxon t JOIN taxon_wiki w ON w.taxon_id = t.id AND w.language = 'de'
            WHERE t."{rank}" = ? ORDER BY t.observation_count DESC LIMIT ?""", (scientific, per_taxon)))
    log(f"  reading {len(titles):,} German species articles")
    votes: dict[str, Counter] = defaultdict(Counter)
    for text in dewiki_pages(sorted(titles)):
        for scientific, name in taxobox_names(text).items():
            votes[scientific][name] += 1
    found = {}
    for tid, (_, scientific) in missing.items():
        if votes.get(scientific) and (name := clean(votes[scientific].most_common(1)[0][0], scientific)):
            found[tid] = name
    return found


def higher_taxon_items(ids: list[int]) -> dict[int, str]:
    items: dict[int, str] = {}
    for start in range(0, len(ids), 1500):
        chunk = ids[start:start + 1500]
        query = f"""
            SELECT ?inat ?item WHERE {{ VALUES ?inat {{ {values(chunk)} }} ?item wdt:P3151 ?inat . }}"""
        for row in cached_sparql("higher", query):
            items.setdefault(int(row["inat"]["value"]), row["item"]["value"].rsplit("/", 1)[-1])
    return items


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--skip-wikidata", action="store_true")
    parser.add_argument("--variants-only", action="store_true",
                        help="only rebuild the other names (vernacular_variant)")
    args = parser.parse_args()

    # The plant catalog (PlantGuide.sqlite) has its own names file and links.
    plants = args.database.name.startswith("Plant")
    names_file = companion_path(args.database, "PlantNames.sqlite" if plants else NAMES)
    global LINKS
    if plants:
        LINKS = HERE / "plant_taxon_links.csv.gz"
    if args.variants_only:
        write_variants(args.database, names_file)
        return
    if not move_in(args.database, names_file, NAMES_TABLES):
        raise SystemExit(f"No vernacular_name table in {args.database} or {names_file}: run build_database.py first")
    connection = sqlite3.connect(args.database)
    species = dict(connection.execute("SELECT id, scientific_name FROM taxon"))
    higher = dict(connection.execute("SELECT id, scientific_name FROM higher_taxon"))
    scientific = {**species, **higher}
    existing = {(tid, lang) for tid, lang in connection.execute("SELECT taxon_id, language FROM vernacular_name")}
    english = {tid for (tid,) in connection.execute(
        "SELECT id FROM taxon WHERE common_name IS NOT NULL UNION SELECT id FROM higher_taxon WHERE common_name IS NOT NULL")}

    log("Reading the iNaturalist archive")
    names = archive_names(set(scientific))
    added = {key: name for key, name in names.items()
             if key not in existing and key[1] not in CATALOG_LANGUAGES}
    # Catalog languages keep build_database.py's preferred names; the archive only fills gaps.
    added.update({key: name for key, name in names.items()
                  if key not in existing and key[1] in CATALOG_LANGUAGES})
    log(f"  {len(added):,} names from the archive")

    if not args.skip_wikidata:
        languages = sorted({lang for _, lang in names} | CATALOG_LANGUAGES | {"en"})
        log(f"Wikidata names for {len(higher):,} classes, orders and families")
        items = higher_taxon_items(sorted(higher))
        for (tid, lang), name in wikidata_names(items, scientific, languages, articles=True, step=100).items():
            if lang == "en":
                if tid not in english:
                    connection.execute("UPDATE higher_taxon SET common_name = ? WHERE id = ?", (name, tid))
            elif (tid, lang) not in existing and (tid, lang) not in added:
                added[(tid, lang)] = name

        ranks = dict(connection.execute("SELECT id, rank FROM higher_taxon"))
        missing = {tid: (ranks[tid], higher[tid]) for tid in sorted(higher)
                   if (tid, "de") not in existing and (tid, "de") not in added}
        log(f"German Wikipedia taxoboxes for {len(missing):,} classes, orders and families")
        found = dewiki_taxobox_names(connection, missing)
        added.update({(tid, "de"): name for tid, name in found.items()})
        log(f"  {len(found):,} German names from taxoboxes")

        with gzip.open(LINKS, "rt", encoding="utf-8") as handle:
            species_items = {int(r["taxon_id"]): r["wikidata"] for r in csv.DictReader(handle)
                             if r["wikidata"] and int(r["taxon_id"]) in species}
        log(f"Wikidata names for {len(species_items):,} species ({', '.join(SPECIES_WIKIDATA_LANGUAGES)})")
        for key, name in wikidata_names(species_items, scientific, list(SPECIES_WIKIDATA_LANGUAGES),
                                        articles=False, step=1000).items():
            if key not in existing and key not in added:
                added[key] = name

    connection.executemany("INSERT INTO vernacular_name (taxon_id, language, name) VALUES (?, ?, ?)",
                           [(tid, lang, name) for (tid, lang), name in sorted(added.items())])
    languages = sorted({lang for (lang,) in connection.execute("SELECT DISTINCT language FROM vernacular_name")} | {"en"})
    connection.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('languages', ?)", (",".join(languages),))
    connection.commit()
    connection.close()
    move_out(args.database, names_file, NAMES_TABLES)
    write_variants(args.database, names_file)  # after move_out, which rewrites the file
    by_language = defaultdict(int)
    for _, lang in added:
        by_language[lang] += 1
    log(f"Added {len(added):,} names in {len(by_language)} languages: "
        + ", ".join(f"{l} {n:,}" for l, n in sorted(by_language.items(), key=lambda x: -x[1])))


if __name__ == "__main__":
    main()
