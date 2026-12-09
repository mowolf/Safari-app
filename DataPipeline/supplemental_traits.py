#!/usr/bin/env python3
"""Prepare and apply field-guide traits from additional licensed datasets."""

import argparse
import csv
import gzip
import io
import json
import re
import sqlite3
import zipfile
from collections import Counter, defaultdict
from math import isfinite
from pathlib import Path
from statistics import median


DATA = Path(__file__).with_name("supplemental_traits")
DATASETS = {
    "odontraits": ("OdonTraits Europe", ("Insecta",)),
    "tetrapodtraits": ("TetrapodTraits", ("Aves", "Mammalia", "Reptilia", "Amphibia")),
    "eupolltrait": ("EuPollTrait", ("Insecta",)),
    "spidertraits": ("World Spider Trait Database (subterranean spiders)", ("Arachnida",)),
    "traitch_spiders": ("TraitCH (spider traits)", ("Arachnida",)),
    "bird_parental_care": ("Lavaniegos-Puebla et al. 2024", ("Aves",)),
    "gossner_arthropods": ("Gossner et al. 2015", ("Insecta", "Arachnida")),
    "animaltraits": ("AnimalTraits", (
        "Amphibia", "Arachnida", "Actinopterygii", "Aves", "Insecta",
        "Mammalia", "Mollusca", "OtherAnimalia", "Reptilia",
    )),
}
HABITAT_PREFERENCES = ("habitat_moisture", "habitat_light")
TRAIT_COLUMNS = (
    "length_cm", "mass_g", "colors", "activity", "lifestyle", "habitats", "larval_diet",
    "parental_care", *HABITAT_PREFERENCES,
)
ODON_MALE_COLORS = "OdonTraits Europe (male colours)"


def numeric_range(value) -> float | None:
    """Typical value of a positive decimal measurement or a short inclusive range."""
    text = str(value).strip().replace(",", ".")
    if not re.fullmatch(r"\d+(?:\.\d+)?(?:\s*[-–]\s*\d+(?:\.\d+)?)?", text):
        return None
    values = [float(x) for x in re.findall(r"\d+(?:\.\d+)?", text)]
    return median(values) if all(x > 0 for x in values) else None


def adult_length_cm(low, high=None) -> float | None:
    values = [value for raw in (low, high) if (value := numeric_range(raw)) is not None and value <= 120]
    return round(median(values) / 10, 3) if values else None


def odontraits(path: Path):
    """Adult lengths and explicitly male colour categories from imago.csv."""
    palette = {
        "azure blue/black": "blue,black", "yellow/black": "yellow,black",
        "red": "red", "metallic green/blue": "green,blue", "brownish": "brown",
        "gray-blue": "grey,blue", "dark/black": "black", "green-yellow": "green,yellow",
    }
    with path.open(encoding="utf-8-sig", newline="") as file:
        for row in csv.DictReader(file):
            yield row["species_name"], {
                "length_cm": adult_length_cm(row["body_size_min"], row["body_size_max"]),
                "colors": palette.get(row["coloration_male"]),
            }


def tetrapodtraits(path: Path):
    """Species-level activity and microhabitat with a documented source."""
    activity = {"Diu": "day", "Noc": "night"}
    microhabitat = {"Fos": "underground", "Ter": "ground", "Aqu": "water", "Arb": "trees", "Aer": "air"}
    with path.open(encoding="utf-8-sig", newline="") as file:
        for row in csv.DictReader(file):
            yield row["Scientific.Name"], {
                "activity": ",".join(value for key, value in activity.items() if row[key] == "1")
                if documented(row, "ActTime") else None,
                "lifestyle": ",".join(value for key, value in microhabitat.items() if row[key] == "1")
                if documented(row, "Habitat") else None,
            }


def documented(row: dict, field: str) -> bool:
    source = row[f"Source{field}"]
    return row[f"Imputed{field}"] == "0" and source not in ("", "NA") and "iucn" not in source.casefold()


POLLINATOR_HABITATS = {
    "temperate_deciduous_forest": "forest", "coniferous_forest": "forest",
    "mediterranean_forest_and_bushes": "woodland,shrubland",
    "wetland_habitat": "wetland", "steppe_habitat": "grassland",
}
POLLINATOR_DIET = {
    "pollen/nectar": "pollen,nectar", "pollen/nectar/oil": "pollen,nectar",
    "zoophagous": "invertebrates", "phytophagous_(bulbs)": "plants",
    "phytophagous_(roots)": "plants", "saprophagous": "detritus",
}


def eupolltrait(path: Path):
    """Use the workbook, which preserves the separator in measured length ranges."""
    from openpyxl import load_workbook

    with zipfile.ZipFile(path) as archive:
        workbook_bytes = archive.read("pollinator_traits_bees_hoverflies_repository/output/traits_raw_bees_hoverflies.xlsx")
    workbook = load_workbook(io.BytesIO(workbook_bytes), read_only=True, data_only=True)
    try:
        rows = workbook["Sheet1"].values
        name = next(rows).index("Genus_and_Species")
        fields = next(rows)
        length, diet = fields.index("Body_length_(mm,_raw_data)"), fields.index("Larval_nutrition")
        habitat_fields = next(rows)
        habitats = [(habitat_fields.index(key), codes) for key, codes in POLLINATOR_HABITATS.items()]
        for row in rows:
            if not row[name]:
                continue
            codes = dict.fromkeys(code for index, values in habitats if row[index] == "yes" for code in values.split(","))
            yield row[name], {
                "length_cm": adult_length_cm(row[length]),
                "habitats": ",".join(codes),
                "larval_diet": POLLINATOR_DIET.get(row[diet]),
            }
    finally:
        workbook.close()


def spidertraits(path: Path):
    """The independently archived European and Macaronesian contribution to WST."""
    with path.open(encoding="utf-8-sig", newline="") as file:
        for row in csv.DictReader(file, delimiter="\t"):
            yield row["Genus_species"], {
                "length_cm": adult_length_cm(row["Body_length_avg"]),
                "lifestyle": "underground" if row["Ecological_classification"] == "Troglobiont" else None,
            }


def traitch_spiders(path: Path):
    """Use the non-imputed spider table, primarily from the World Spider Trait Database."""
    activity = {"Diurnal": "day", "Nocturnal": "night", "Cathemeral": "day,night"}
    with path.open(encoding="utf-8-sig", newline="") as file:
        for row in csv.DictReader(file, delimiter=" "):
            if row["Order"] != "Araneae" or row["taxonRank"] != "SPECIES":
                continue
            yield row["Species"], {
                "length_cm": adult_length_cm(row["BodyLength_mm"]),
                "activity": activity.get(row["Activity"]),
                "habitat_moisture": row["Moisture_class"] if row["Moisture_class"] != "NA" else None,
                "habitat_light": row["Light_class"] if row["Light_class"] != "NA" else None,
            }


def bird_parental_care(path: Path):
    """Read documented care types from the 2024 Dryad release."""
    modes = {"P": "both", "C": "cooperative", "M": "male", "F": "female", "N": "none"}
    species = set()
    with path.open(encoding="utf-8-sig", newline="") as file:
        for index, row in enumerate(csv.DictReader(file, strict=True), start=1):
            name = (row.get("species") or "").strip().replace("_", " ")
            mode = modes.get(row.get("pc.mode"))
            if row.get("") != str(index) or not name or not mode or name in species:
                raise ValueError(f"Invalid bird parental-care record at row {index}")
            species.add(name)
            yield name, {"parental_care": mode}
    if len(species) != 5438:
        raise ValueError(f"Expected 5,438 bird parental-care records, found {len(species):,}")


def gossner_arthropods(path: Path):
    """Mean body length across the sexes from the German grassland arthropod table."""
    # The original release uses Latin-1 in the author column.
    with path.open(encoding="latin-1", newline="") as file:
        for row in csv.DictReader(file, delimiter="\t"):
            name = " ".join(row["SpeciesID"].split())
            if len(name.split()) == 2:
                yield name, {"length_cm": adult_length_cm(row["Body_Size"])}


def animaltraits(path: Path):
    """Use the median of the published body masses, weighting each study equally."""
    metadata_fields = ("body mass - method", "body mass - comments", "body mass - metadata comment")
    non_comparable = re.compile(
        r"\b(?:larv\w*|nymph\w*|pupae?|juvenil\w*|tadpoles?|life stages?|castes?|dry (?:body )?(?:mass|weight))\b",
        re.IGNORECASE,
    )
    studies = defaultdict(lambda: defaultdict(list))
    with path.open(encoding="utf-8-sig", newline="") as file:
        for row in csv.DictReader(file):
            name = " ".join(row["species"].split())
            publication = row["fullReference"].strip()
            if len(name.split()) != 2 or row["body mass - units"] != "kg" or not publication:
                continue
            if non_comparable.search(" ".join([publication, *(row[field] for field in metadata_fields)])):
                continue
            # This wolf-spider study is incorrectly cited for a species of mite.
            if name == "Cilliba cassidea" and "10.1098/rspb.1998.0560" in publication:
                continue
            try:
                mass_g = float(row["body mass"]) * 1000
            except ValueError:
                continue
            if isfinite(mass_g) and mass_g > 0:
                studies[name][publication].append(mass_g)
    for name, publications in studies.items():
        yield name, {"mass_g": median(median(values) for values in publications.values())}


READERS = {
    "odontraits": odontraits, "tetrapodtraits": tetrapodtraits, "eupolltrait": eupolltrait, "spidertraits": spidertraits,
    "traitch_spiders": traitch_spiders, "bird_parental_care": bird_parental_care,
    "gossner_arthropods": gossner_arthropods, "animaltraits": animaltraits,
}


def prepare(dataset: str, path: Path, output: Path) -> int:
    records = {}
    for name, traits in READERS[dataset](path):
        traits = {key: value for key, value in traits.items() if value}
        if name and traits:
            records[name.strip()] = traits
    if not records:
        raise ValueError(f"No usable traits in {dataset}")
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("wb") as file:
        with gzip.GzipFile(filename="", fileobj=file, mode="wb", mtime=0) as compressed:
            for name, traits in sorted(records.items()):
                compressed.write((json.dumps([name, traits], ensure_ascii=False, separators=(",", ":")) + "\n").encode())
    return len(records)


def apply_dataset(connection: sqlite3.Connection, dataset: str, path: Path) -> Counter:
    source, groups = DATASETS[dataset]
    with gzip.open(path, "rt", encoding="utf-8") as file:
        data = dict(json.loads(line) for line in file)
    fields = ", ".join(f"tt.{key}" for key in TRAIT_COLUMNS)
    placeholders = ", ".join("?" for _ in groups)
    catalog = connection.execute(f"""
        SELECT t.id, t.scientific_name, t.iconic_group, tt.sources, tt.wingspan_cm, {fields}
        FROM taxon t LEFT JOIN taxon_trait tt ON t.id = tt.taxon_id
        WHERE t.iconic_group IN ({placeholders})
        """, groups)
    matches = defaultdict(list)
    for taxon_id, name, group, sources, wingspan, *values in catalog:
        if name in data:
            matches[name].append((taxon_id, group, sources, wingspan, dict(zip(TRAIT_COLUMNS, values))))

    counts = Counter()
    for name, rows in matches.items():
        if len(rows) != 1:
            continue
        taxon_id, group, sources, wingspan, values = rows[0]
        if dataset == "animaltraits" and (values["length_cm"] or (group == "Insecta" and wingspan)):
            continue
        updates = {key: data[name][key] for key, value in values.items()
                   if value in (None, "") and key in data[name]}
        if not updates:
            continue
        counts.update(updates.keys())
        if "length_cm" in updates:
            updates["length_kind"] = "body" if dataset == "gossner_arthropods" else "total"
        label = ODON_MALE_COLORS if dataset == "odontraits" and "colors" in updates else source
        source_list = (sources or "").split(",") if sources else []
        updates["sources"] = ",".join(dict.fromkeys([*source_list, label]))
        assignments = ", ".join(f"{key} = ?" for key in updates)
        connection.execute("INSERT OR IGNORE INTO taxon_trait(taxon_id) VALUES (?)", (taxon_id,))
        connection.execute(f"UPDATE taxon_trait SET {assignments} WHERE taxon_id = ?", (*updates.values(), taxon_id))
    return counts


def apply_supplemental_traits(connection: sqlite3.Connection, path: Path = DATA) -> dict[str, Counter]:
    if not connection.in_transaction:
        connection.execute("BEGIN IMMEDIATE")
    columns = {row[1] for row in connection.execute("PRAGMA table_info(taxon_trait)")}
    for column in HABITAT_PREFERENCES:
        if column not in columns:
            connection.execute(f"ALTER TABLE taxon_trait ADD COLUMN {column} TEXT")
    return {dataset: apply_dataset(connection, dataset, path / f"{dataset}.jsonl.gz") for dataset in DATASETS}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_cmd = commands.add_parser("prepare")
    prepare_cmd.add_argument("dataset", choices=READERS)
    prepare_cmd.add_argument("release_file", type=Path)
    apply_cmd = commands.add_parser("apply")
    apply_cmd.add_argument("database", type=Path)
    args = parser.parse_args()
    if args.command == "prepare":
        count = prepare(args.dataset, args.release_file, DATA / f"{args.dataset}.jsonl.gz")
        print(f"{args.dataset}: prepared traits for {count:,} species")
    else:
        with sqlite3.connect(args.database.resolve().as_uri() + "?mode=rw", uri=True) as connection:
            for dataset, counts in apply_supplemental_traits(connection).items():
                print(f"{dataset}: {dict(counts)}")


if __name__ == "__main__":
    main()
