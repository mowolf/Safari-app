#!/usr/bin/env python3
"""Flower and fruit colour, height, toxicity and leaf retention from USDA PLANTS (public domain).

    python3 DataPipeline/usda_plants.py AnimalGuide/Resources/PlantGuide.sqlite [--fetch-only]

The USDA PLANTS database (plants.usda.gov, Natural Resources Conservation Service) has
characteristics for about 2,200 North American plants. `characteristicSearchResults` lists
them; `PlantCharacteristics/<id>` gives each one's values. Both are cached in `.cache/usda/`.
Writes these `plant_trait` columns (added if missing), matched by scientific name or a USDA
synonym:
    flower_color, fruit_color   lower-case colour names ("red", "white", ...)
    height_m                    mature height in metres
    toxicity                    none | slight | moderate | severe
    evergreen                   1 leaves kept over winter, 0 deciduous
and adds "usda_plants" to `sources`.
"""

import argparse
import json
import re
import sqlite3
import time
import urllib.request
from pathlib import Path

from build_database import log

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "usda"
API = "https://plantsservices.sc.egov.usda.gov/api/"
COLUMNS = {"flower_color": "TEXT", "fruit_color": "TEXT", "height_m": "REAL", "toxicity": "TEXT",
           "evergreen": "INTEGER"}


def get(path: str, cache: Path):
    if cache.exists():
        return json.loads(cache.read_text())
    for attempt in range(6):
        try:
            request = urllib.request.Request(API + path, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
            with urllib.request.urlopen(request, timeout=120) as resp:
                data = json.load(resp)
            break
        except Exception as exc:
            log(f"  {path}: {exc}; retrying")
            time.sleep(10 * (attempt + 1))
    else:
        raise RuntimeError(f"USDA did not answer: {path}")
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_text(json.dumps(data))
    time.sleep(0.3)
    return data


def traits(values: dict[str, str]) -> dict:
    result = {}
    for column, name in (("flower_color", "Flower Color"), ("fruit_color", "Fruit/Seed Color")):
        if values.get(name):
            result[column] = values[name].strip().lower()
    height = values.get("Height, Mature (feet)")
    if height and re.fullmatch(r"[0-9.]+", height) and float(height) > 0:
        result["height_m"] = round(float(height) * 0.3048, 2)
    toxicity = (values.get("Toxicity") or "").strip().lower()
    if toxicity in ("none", "slight", "moderate", "severe"):
        result["toxicity"] = toxicity
    retention = (values.get("Leaf Retention") or "").strip().lower()
    if retention in ("yes", "no"):
        result["evergreen"] = int(retention == "yes")
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("catalog", type=Path)
    parser.add_argument("--fetch-only", action="store_true")
    args = parser.parse_args()

    plants = get("characteristicSearchResults", CACHE / "char.json")
    by_name: dict[str, dict] = {}
    for index, plant in enumerate(plants, 1):
        rows = get(f"PlantCharacteristics/{plant['id']}", CACHE / "char" / f"{plant['id']}.json")
        values = {r["PlantCharacteristicName"]: r["PlantCharacteristicValue"] for r in rows}
        found = traits(values)
        if found:
            for name in [plant["scientificNameWithoutAuthor"]] + [s["scientificNameWithoutAuthor"]
                                                                  for s in plant.get("synonyms") or []]:
                by_name.setdefault(name, found)
        if index % 500 == 0:
            log(f"  {index:,} / {len(plants):,}")
    if args.fetch_only:
        return

    db = sqlite3.connect(args.catalog)
    existing = {r[1] for r in db.execute("PRAGMA table_info(plant_trait)")}
    for column, kind in COLUMNS.items():
        if column not in existing:
            db.execute(f"ALTER TABLE plant_trait ADD COLUMN {column} {kind}")
    db.execute(f"UPDATE plant_trait SET {', '.join(f'{c} = NULL' for c in COLUMNS)}")
    matched = 0
    for tid, name in db.execute("SELECT id, scientific_name FROM taxon").fetchall():
        found = by_name.get(name)
        if not found:
            continue
        matched += 1
        db.execute("INSERT OR IGNORE INTO plant_trait (taxon_id) VALUES (?)", (tid,))
        db.execute(f"UPDATE plant_trait SET {', '.join(f'{c} = ?' for c in found)} WHERE taxon_id = ?",
                   (*found.values(), tid))
        sources = db.execute("SELECT sources FROM plant_trait WHERE taxon_id = ?", (tid,)).fetchone()[0]
        names = [s for s in (sources or "").split(",") if s]
        if "usda_plants" not in names:
            db.execute("UPDATE plant_trait SET sources = ? WHERE taxon_id = ?", (",".join(names + ["usda_plants"]), tid))
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('usda_plants', ?)", (time.strftime("%Y-%m-%d"),))
    db.commit()
    db.execute("VACUUM")
    log(f"USDA PLANTS characteristics for {matched:,} taxa")


if __name__ == "__main__":
    main()
