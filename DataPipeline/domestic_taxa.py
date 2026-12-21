#!/usr/bin/env python3
"""Adds the domestic animals of domestic_animals.tsv to the animal catalog, flagged
`taxon.domestic = 1` (so lists can filter them later).

Range maps don't describe domestic animals (a cat's follows people, and many domestic
forms have none), so `build_database.py` sets them aside and this script adds them:

- the taxon row from the iNaturalist API (taxonomy, English name, observations
  worldwide); varieties are allowed, e.g. the domestic chicken;
- the countries with at least --min-observations iNaturalist observations, captive ones
  included (pets and livestock are "captive"), with the counts; subregions and continents
  are summed up from them. No range map: the app shows the country list;
- names in every language iNaturalist has (AnimalNames.sqlite), with the other English
  and catalog-language names as variants (Chicken, Hen, Rooster ...);
- Wikipedia article titles from Wikidata (taxon_wiki).

Run it after build_database.py (which calls it) or on an existing catalog; it replaces
earlier rows of these taxa. Traits, notes and sounds come with the regular steps
(build_traits.py, wikipedia_facts.py, inat_sounds.py) on the next full run. Photo
identification needs their embeddings: bioclip/add_embeddings.py --domestic.

    python3 domestic_taxa.py ../AnimalGuide/Resources/AnimalGuide.sqlite
"""
from __future__ import annotations

import argparse
import json
import sqlite3
import urllib.parse
from collections import defaultdict
from pathlib import Path

from build_database import fetch_country_places, group_for, inat_get, load_domestic, log, slug
from build_links import LANGUAGES as WIKI_LANGUAGES, query_titles
from companions import companion_path

HERE = Path(__file__).resolve().parent
CATALOG_LANGUAGES = {"de", "fr", "es", "it", "nl", "pt"}  # variants are kept for these and English
# iNaturalist locales whose code differs from the catalog's.
LOCALES = {"zh-CN": "zh-Hans", "zh": "zh-Hant", "zh-TW": "zh-Hant", "zh-HK": "zh-Hant", "no": "nb"}
SCHEMA_COLUMN = "ALTER TABLE taxon ADD COLUMN domestic INTEGER NOT NULL DEFAULT 0"


def lookup(name: str) -> dict:
    """The active iNaturalist taxon with exactly this name, with all its names."""
    found = inat_get("taxa?" + urllib.parse.urlencode({"q": name, "per_page": 30}))["results"]
    match = next((t for t in found if t["name"] == name and t.get("is_active", True)), None)
    if not match:
        raise SystemExit(f"{name!r} is not an iNaturalist taxon name; fix domestic_animals.tsv")
    return inat_get(f"taxa/{match['id']}?all_names=true")["results"][0]


def taxon_row(t: dict) -> dict:
    ranks = {a["rank"]: a for a in t["ancestors"]}
    parts = t["name"].split()

    def name(rank):
        return ranks[rank]["name"] if rank in ranks else None

    row = {"id": t["id"], "scientific_name": t["name"], "common_name": t.get("preferred_common_name"),
           "rank": t["rank"], "phylum": name("phylum"), "class": name("class"), "order": name("order"),
           "family": name("family"), "genus": name("genus") or parts[0],
           "observation_count": t.get("observations_count") or 0, "parent_id": t.get("parent_id")}
    row["iconic_group"] = group_for(row)
    row["higher"] = {rank: (ranks[rank]["id"], ranks[rank]["name"], ranks[rank].get("preferred_common_name"))
                     for rank in ("class", "order", "family") if rank in ranks}
    return row


def names(t: dict) -> dict[str, list[str]]:
    """{language: names, preferred first} from iNaturalist's names (not scientific)."""
    by_language: dict[str, list[tuple[int, str]]] = defaultdict(list)
    for n in t.get("names", []):
        locale = n.get("locale")
        if not locale or locale in ("sci", "und") or not n.get("is_valid", True):
            continue
        by_language[LOCALES.get(locale, locale)].append((n.get("position") or 0, n["name"]))
    result = {}
    for language, items in by_language.items():
        ordered = []
        for _, name in sorted(items):
            if name.casefold() not in {o.casefold() for o in ordered}:
                ordered.append(name)
        result[language] = ordered
    if t.get("preferred_common_name") and "en" in result:
        result["en"] = [t["preferred_common_name"]] + [n for n in result["en"] if n != t["preferred_common_name"]]
    return result


def country_counts(taxa: list[dict], regions: list[dict], cache: Path) -> dict[str, dict[int, int]]:
    """{country region id: {taxon id: observations, captive included}}."""
    cache.mkdir(parents=True, exist_ok=True)
    places = fetch_country_places(regions, cache)
    # species_counts rolls varieties up into their species (chickens into the red
    # junglefowl), so those are counted one by one, where their species was seen at all.
    below = {t["id"]: t["parent_id"] for t in taxa if t["rank"] != "species"}
    species = sorted({t["id"] for t in taxa if t["rank"] == "species"} | set(below.values()))
    path = cache / "domestic_country_counts.json"
    counts: dict[str, dict[str, int]] = json.loads(path.read_text()) if path.exists() else {}
    todo = [r for r in regions if places.get(r["id"])]
    for i, r in enumerate(todo, 1):
        done = counts.setdefault(r["id"], {})
        place = places[r["id"]]
        missing_species = [tid for tid in species if str(tid) not in done]
        if missing_species:
            ids = ",".join(map(str, missing_species))
            data = inat_get(f"observations/species_counts?place_id={place}&taxon_id={ids}&verifiable=any&per_page=200")
            found = {row["taxon"]["id"]: row["count"] for row in data["results"]}
            for tid in missing_species:
                done[str(tid)] = found.get(tid, 0)
        for tid, parent in below.items():
            if str(tid) not in done and done.get(str(parent), 0) < 3:
                done[str(tid)] = 0
            elif str(tid) not in done:
                data = inat_get(f"observations?place_id={place}&taxon_id={tid}&verifiable=any&per_page=0")
                done[str(tid)] = data["total_results"]
        path.write_text(json.dumps(counts))
        if i % 25 == 0:
            log(f"  {i}/{len(todo)} countries")
    return {rid: {int(k): v for k, v in c.items()} for rid, c in counts.items()}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("catalog", type=Path, help="AnimalGuide.sqlite (its companion files are found next to it)")
    p.add_argument("--domestic", type=Path, default=HERE / "domestic_animals.tsv")
    p.add_argument("--cache", type=Path, default=HERE / ".cache")
    p.add_argument("--min-observations", type=int, default=3,
                   help="iNaturalist observations (captive included) that put an animal in a country")
    a = p.parse_args()
    add_domestic_taxa(a.catalog, a.domestic, a.cache, a.min_observations)


def add_domestic_taxa(catalog: Path, domestic: Path, cache: Path, min_observations: int = 3) -> None:
    removed, _ = load_domestic(domestic)
    log(f"Looking up {len(removed)} domestic animals on iNaturalist")
    raw = [lookup(name) for name in sorted(removed)]
    taxa = [taxon_row(t) for t in raw]
    ids = [t["id"] for t in taxa]

    db = sqlite3.connect(catalog)
    if "domestic" not in {row[1] for row in db.execute("PRAGMA table_info(taxon)")}:
        db.execute(SCHEMA_COLUMN)
    # A fresh build_database.py catalog has no taxon_wiki yet (build_links.py creates it).
    db.execute("CREATE TABLE IF NOT EXISTS taxon_wiki (taxon_id INTEGER NOT NULL, language TEXT NOT NULL, "
               "title TEXT NOT NULL, PRIMARY KEY (taxon_id, language)) WITHOUT ROWID")
    regions = [dict(zip(("key", "id", "name", "label_lat", "label_lon", "continent", "subregion"), row))
               for row in db.execute("SELECT key, id, name, label_lat, label_lon, continent, subregion "
                                     "FROM region WHERE kind = 'country'")]
    key_of = {rid: key for key, rid in db.execute("SELECT key, id FROM region")}
    counts = country_counts(taxa, regions, cache)

    marks = ",".join("?" * len(ids))
    db.execute(f"DELETE FROM region_taxon WHERE taxon_id IN ({marks})", ids)
    db.execute(f"DELETE FROM taxon WHERE id IN ({marks})", ids)
    db.execute(f"DELETE FROM taxon_wiki WHERE taxon_id IN ({marks})", ids)
    for t in taxa:
        per_region: dict[str, int] = defaultdict(int)
        countries = 0
        for r in regions:
            n = counts.get(r["id"], {}).get(t["id"], 0)
            if n < min_observations:
                continue
            countries += 1
            for rid in (r["id"], f"subregion:{slug(r['subregion'])}", f"continent:{slug(r['continent'])}"):
                if rid in key_of:
                    per_region[rid] += n
        db.execute("INSERT INTO taxon (id, scientific_name, common_name, rank, iconic_group, phylum, class, "
                   '"order", family, genus, region_count, observation_count, domestic) '
                   "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,1)",
                   (t["id"], t["scientific_name"], t["common_name"], t["rank"], t["iconic_group"], t["phylum"],
                    t["class"], t["order"], t["family"], t["genus"], countries, t["observation_count"]))
        db.executemany("INSERT INTO region_taxon VALUES (?,?,?)",
                       [(key_of[rid], t["id"], n) for rid, n in per_region.items()])
        for rank, (hid, hname, hcommon) in t["higher"].items():
            db.execute("INSERT OR IGNORE INTO higher_taxon VALUES (?,?,?,?)", (hid, rank, hname, hcommon))
        log(f"  {t['scientific_name']} ({t['common_name']}): {countries} countries")
    db.execute("UPDATE region SET taxon_count = (SELECT count(*) FROM region_taxon rt WHERE rt.region_key = region.key)")

    # Wikipedia titles, as build_links.py writes them.
    rows = query_titles(ids)
    titles = {}
    for row in rows:
        if "simple.wikipedia" in row["wiki"]["value"]:
            continue
        inat, lang = int(row["inat"]["value"]), row["lang"]["value"]
        if lang in WIKI_LANGUAGES:
            titles.setdefault((inat, lang), row["title"]["value"])
    db.executemany("INSERT OR REPLACE INTO taxon_wiki VALUES (?,?,?)",
                   [(tid, lang, title) for (tid, lang), title in titles.items()])
    db.commit()
    db.close()
    log(f"  {len(titles)} Wikipedia titles")

    # No range maps: a domestic animal's follows people (the app shows the countries).
    ranges = catalog.with_name("AnimalRanges.sqlite")
    if ranges.exists():
        with sqlite3.connect(ranges) as rdb:
            rdb.execute(f"DELETE FROM taxon_range WHERE taxon_id IN ({marks})", ids)

    # Names in every language, and the other names as variants.
    names_db = sqlite3.connect(companion_path(catalog, "AnimalNames.sqlite"))
    # ... nor vernacular_variant (vernacular_names.py creates it).
    names_db.execute("CREATE TABLE IF NOT EXISTS vernacular_variant (taxon_id INTEGER NOT NULL, language TEXT NOT NULL, "
                     "position INTEGER NOT NULL, name TEXT NOT NULL, PRIMARY KEY (taxon_id, language, position)) WITHOUT ROWID")
    names_db.execute(f"DELETE FROM vernacular_name WHERE taxon_id IN ({marks})", ids)
    names_db.execute(f"DELETE FROM vernacular_variant WHERE taxon_id IN ({marks})", ids)
    preferred, variants = [], []
    for t, r in zip(taxa, raw):
        for language, found in names(r).items():
            if language != "en":
                preferred.append((t["id"], language, found[0]))
            if language == "en" or language in CATALOG_LANGUAGES:
                rest = found[1:] if language != "en" or found[0] == t["common_name"] else found
                variants += [(t["id"], language, i, n) for i, n in enumerate(rest)]
    names_db.executemany("INSERT INTO vernacular_name VALUES (?,?,?)", preferred)
    names_db.executemany("INSERT INTO vernacular_variant VALUES (?,?,?,?)", variants)
    names_db.commit()
    names_db.close()
    log(f"Added {len(taxa)} domestic animals: {len(preferred)} names, {len(variants)} other names")


if __name__ == "__main__":
    main()
