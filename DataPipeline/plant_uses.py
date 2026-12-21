#!/usr/bin/env python3
"""Add what people use a plant or fungus for (fruit, spice, wood, medicine …) to the plant
catalog, from Wikidata (CC0).

    python3 DataPipeline/plant_uses.py AnimalGuide/Resources/PlantGuide.sqlite [--refresh]

Wikidata links a taxon to its products with "this taxon is source of" (P1672) on the taxon,
or "natural product of taxon" (P1582) on the product: *Malus domestica* → apple,
*Quercus robur* → oak wood, *Cinnamomum verum* → cinnamon. Each product is sorted into the
app's use keywords by what it is an instance or subclass of (transitively): apple is a
fruit, cinnamon a spice, oak wood a type of wood. A product can give several uses; one that
matches no category is dropped (scents, chemical compounds, plant parts …).

Taxa are joined to the catalog through their iNaturalist id (P3151), like `build_links.py`.
Writes `plant_trait.uses` (see `plant_traits.py`). Answers are cached in
`.cache/wikidata/plant_products.json` and `.cache/wikidata/plant_product_uses.json`.
"""

import argparse
import json
import sqlite3
from collections import Counter, defaultdict
from pathlib import Path

from build_links import log, sparql
from plant_traits import clear_source, drop_empty_rows, set_sources

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "wikidata"
SOURCE = "wikidata_uses"

# Use keyword (the app's `PlantUse`, in its display order) -> Wikidata classes.
USES = {
    "fruit": ["Q3314483"],                          # fruit (food)
    "vegetable": ["Q11004"],
    "nut": ["Q11009", "Q3320037"],
    "grain": ["Q12117", "Q2995529", "Q3774990"],    # cereal, grain, cereal grain
    "legume": ["Q145909", "Q379813"],               # legume, bean
    "spice": ["Q42527"],
    "herb": ["Q207123", "Q120105676"],              # herb, culinary herb
    "beverage": ["Q40050", "Q8492"],                # drink, juice
    "oil": ["Q4739805", "Q427457", "Q7445643"],     # vegetable oil, cooking oil, seed oil
    "sweetener": ["Q11002", "Q3400794"],            # sugar, sweetener
    "mushroom": ["Q654236"],                        # edible mushroom
    "medicine": ["Q12140", "Q735160", "Q95997873", "Q27684991"],  # medication, crude drug, herbal medicinal product, kampo herb
    "wood": ["Q287", "Q1493054"],                   # wood, type of wood
    "fibre": ["Q20026824", "Q10282072"],            # plant fiber, textile fiber
    "dye": ["Q189720", "Q63400180"],                # dye, natural dye
    "resin": ["Q145205", "Q40034430", "Q131877"],   # resin, plant resin, natural rubber
}
ORDER = list(USES)
# Products per classification query; the transitive subclass paths time out for larger batches.
BATCH = 100


def qid(row: dict, key: str) -> str:
    return row[key]["value"].rsplit("/", 1)[1]


def products(refresh: bool) -> dict[int, set[str]]:
    """iNaturalist taxon id -> Wikidata products."""
    path = CACHE / "plant_products.json"
    if path.exists() and not refresh:
        rows = json.loads(path.read_text())
    else:
        rows = sparql("""
SELECT ?inat ?product WHERE {
  { ?taxon wdt:P1672 ?product } UNION { ?product wdt:P1582 ?taxon }
  ?taxon wdt:P3151 ?inat .
}""")
        CACHE.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(rows))
    result: dict[int, set[str]] = defaultdict(set)
    for row in rows:
        if row["inat"]["value"].isdigit():
            result[int(row["inat"]["value"])].add(qid(row, "product"))
    return result


def product_uses(items: list[str], refresh: bool) -> dict[str, list[str]]:
    """Product -> use keywords, from its classes (P31/P279*, P279*)."""
    path = CACHE / "plant_product_uses.json"
    cached: dict[str, list[str]] = {} if refresh or not path.exists() else json.loads(path.read_text())
    missing = [item for item in items if item not in cached]
    root_use = {root: use for use, roots in USES.items() for root in roots}
    roots = " ".join(f"wd:{root}" for root in root_use)
    for start in range(0, len(missing), BATCH):
        chunk = missing[start:start + BATCH]
        found: dict[str, set[str]] = {item: set() for item in chunk}
        for row in sparql(f"""
SELECT DISTINCT ?p ?root WHERE {{
  VALUES ?p {{ {' '.join(f'wd:{item}' for item in chunk)} }}
  VALUES ?root {{ {roots} }}
  {{ ?p wdt:P31/wdt:P279* ?root }} UNION {{ ?p wdt:P279* ?root }}
}}"""):
            found[qid(row, "p")].add(root_use[qid(row, "root")])
        for item, uses in found.items():
            cached[item] = sorted(uses, key=ORDER.index)
        CACHE.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(cached))
        log(f"  classified {min(start + BATCH, len(missing)):,} / {len(missing):,} products")
    return cached


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--refresh", action="store_true", help="ask Wikidata again instead of using the cache")
    args = parser.parse_args()

    db = sqlite3.connect(args.database)
    catalog = {row[0] for row in db.execute("SELECT id FROM taxon")}
    by_taxon = {taxon: items for taxon, items in products(args.refresh).items() if taxon in catalog}
    items = sorted({item for items in by_taxon.values() for item in items})
    log(f"{len(by_taxon):,} catalog taxa with {len(items):,} Wikidata products")
    uses_of = product_uses(items, args.refresh)

    clear_source(db, SOURCE, ["uses"])
    counts = Counter()
    written = 0
    for taxon_id, items in by_taxon.items():
        uses = {use for item in items for use in uses_of.get(item, [])}
        if not uses:
            continue
        keywords = sorted(uses, key=ORDER.index)
        db.execute("INSERT OR IGNORE INTO plant_trait (taxon_id) VALUES (?)", (taxon_id,))
        db.execute("UPDATE plant_trait SET uses = ? WHERE taxon_id = ?", (",".join(keywords), taxon_id))
        set_sources(db, taxon_id, SOURCE)
        counts.update(keywords)
        written += 1
    drop_empty_rows(db)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('plant_uses', 'Wikidata P1672/P1582, CC0')")
    db.commit()
    db.execute("VACUUM")
    log(f"Uses for {written:,} taxa: {dict(counts)}")


if __name__ == "__main__":
    main()
