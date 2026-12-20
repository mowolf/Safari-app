#!/usr/bin/env python3
"""Add growth forms (tree, shrub, perennial …) to the plant catalog from Kew's World Checklist
of Vascular Plants (WCVP, CC BY 4.0).

    python3 DataPipeline/plant_growth_forms.py AnimalGuide/Resources/PlantGuide.sqlite

Stores WCVP's `lifeform_description` ("tree", "shrub or tree", "perennial", "climbing
shrub" …) in `taxon.growth_form`, matched by species name (accepted names first, then
synonyms, which carry the accepted species' life form). The app's "Trees" quick link
lists every species whose growth form contains the word "tree". Run it after
`build_database.py --kingdom plants`. The checklist is cached in `.cache/wcvp.zip`.
"""

import argparse
import csv
import io
import sqlite3
import urllib.request
import zipfile
from collections import Counter
from pathlib import Path

from build_links import USER_AGENT, log

HERE = Path(__file__).resolve().parent
WCVP_URL = "https://sftp.kew.org/pub/data-repositories/WCVP/wcvp.zip"
WCVP = HERE / ".cache" / "wcvp.zip"


def download() -> Path:
    if not WCVP.exists():
        WCVP.parent.mkdir(parents=True, exist_ok=True)
        log(f"Downloading {WCVP_URL}")
        request = urllib.request.Request(WCVP_URL, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(request, timeout=600) as response:
            WCVP.with_suffix(".part").write_bytes(response.read())
        WCVP.with_suffix(".part").rename(WCVP)
    return WCVP


def species_key(name: str) -> str | None:
    """'Quercus robur' from any species or infraspecific name; None above species."""
    parts = name.replace("×", "").split()
    return f"{parts[0]} {parts[1]}".lower() if len(parts) >= 2 else None


def life_forms(archive: Path) -> dict[str, str]:
    """Species name -> life form; accepted names win over synonyms."""
    accepted: dict[str, str] = {}
    by_id: dict[str, str] = {}
    synonyms: list[tuple[str, str]] = []
    with zipfile.ZipFile(archive) as zf, zf.open("wcvp_names.csv") as raw:
        rows = csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8"), delimiter="|")
        for row in rows:
            if row["taxon_rank"] != "Species":
                continue
            key = species_key(f"{row['genus']} {row['species']}")
            if not key:
                continue
            if row["taxon_status"] == "Accepted":
                if row["lifeform_description"]:
                    accepted[key] = row["lifeform_description"].strip()
                    by_id[row["plant_name_id"]] = accepted[key]
            elif row["accepted_plant_name_id"]:
                synonyms.append((key, row["accepted_plant_name_id"]))
    forms = dict(accepted)
    for key, accepted_id in synonyms:
        if key not in forms and accepted_id in by_id:
            forms[key] = by_id[accepted_id]
    return forms


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    args = parser.parse_args()

    forms = life_forms(download())
    log(f"{len(forms):,} species names with a life form in WCVP")
    db = sqlite3.connect(args.database)
    columns = {row[1] for row in db.execute("PRAGMA table_info(taxon)")}
    if "growth_form" not in columns:
        db.execute("ALTER TABLE taxon ADD COLUMN growth_form TEXT")
    db.execute("UPDATE taxon SET growth_form = NULL")
    updates = []
    groups = Counter()
    trees = Counter()
    # WCVP covers vascular plants only; a moss or fungus sharing a binomial is not a match.
    vascular = ("FloweringPlants", "Conifers", "Ferns")
    for taxon_id, name, group in db.execute(
            "SELECT id, scientific_name, iconic_group FROM taxon WHERE iconic_group IN (?, ?, ?)", vascular):
        form = forms.get(species_key(name) or "")
        if form:
            updates.append((form, taxon_id))
            groups[group] += 1
            if "tree" in form.split():
                trees[group] += 1
    db.executemany("UPDATE taxon SET growth_form = ? WHERE id = ?", updates)
    db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('growth_forms', 'WCVP (Kew), CC BY 4.0')")
    db.commit()
    db.execute("VACUUM")
    log(f"Growth forms for {len(updates):,} taxa: {dict(groups)}; trees: {dict(trees)}")


if __name__ == "__main__":
    main()
