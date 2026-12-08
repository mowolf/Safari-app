#!/usr/bin/env python3
"""Prepare and apply color tags from Han et al. (2026), Dryad, CC0."""

import argparse
import csv
import gzip
import io
import json
import sqlite3
import zipfile
from collections import Counter, defaultdict
from pathlib import Path


DATA = Path(__file__).with_name("bird_plumage.csv.gz")
SOURCE = "Han et al. 2026"
PALETTE = {"black", "white", "grey", "brown", "red", "yellow", "green", "blue"}
CLASS_COLUMNS = {f"color{i}" for i in range(1, 25)}


def scientific_name(name: str) -> str:
    return " ".join(name.casefold().split())


def ranked_colors(shares: Counter) -> list[str]:
    return sorted(shares, key=lambda color: (-shares[color], color))


def plumage_variants(forms: dict[tuple[str, str], Counter]) -> list[tuple[str, str, list[str]]]:
    male = ranked_colors(forms.get(("male", ""), Counter()))
    female = ranked_colors(forms.get(("female", ""), Counter()))
    variants = []
    if male and female and male != female:
        variants.extend([("male", "", male), ("female", "", female)])
    variants.extend((sex, morph, ranked_colors(shares))
                    for (sex, morph), shares in sorted(forms.items())
                    if morph and shares)
    return variants


def prepare(archive: Path, output: Path) -> int:
    """Reduce two tables from Dryad's Data_S1.zip to one row per species."""
    species: dict[str, Counter] = defaultdict(Counter)
    forms: dict[str, dict[tuple[str, str], Counter]] = defaultdict(lambda: defaultdict(Counter))
    with zipfile.ZipFile(archive) as bundle:
        with bundle.open("Data_S1/RGB_values_for_color_classification.csv") as palette_file:
            palette = {
                row["Color classification"]: row["Colors"].strip().lower().replace("gray", "grey")
                for row in csv.DictReader(io.TextIOWrapper(palette_file, encoding="utf-8-sig"))
            }
        if palette.keys() != CLASS_COLUMNS or set(palette.values()) != PALETTE:
            raise ValueError("Unexpected Dryad color classes")

        with bundle.open("Data_S1/Information_for_Illustrations_and_proportion_of_24_colors.csv") as images:
            for row in csv.DictReader(io.TextIOWrapper(images, encoding="utf-8-sig")):
                if row["Age"] in ("Juvenile", "Immature"):
                    continue
                scores: Counter = Counter()
                for column, color in palette.items():
                    share = float(row[column])
                    if not 0 <= share <= 1:
                        raise ValueError(f"Invalid color proportion for illustration {row['Illustration_id']}")
                    scores[color] += share
                # Near-white pixels are common even in plates of all-black birds.
                # Require white to cover a substantial fraction before tagging it.
                name = scientific_name(row["Sci_name"])
                sex = row["Sex"].lower() if row["Sex"] in ("Male", "Female") else ""
                morph = row["Morph"].strip()
                if morph.casefold() == "none":
                    morph = ""
                palettes = [species[name]]
                if sex:
                    palettes.append(forms[name][sex, ""])
                if morph:
                    palettes.append(forms[name][sex, morph])
                for color, share in scores.items():
                    minimum = 0.30 if color == "white" else 0.10
                    if share >= minimum:
                        for strongest in palettes:
                            strongest[color] = max(strongest[color], share)

    tagged = {name: shares for name, shares in species.items() if shares}
    if not tagged:
        raise ValueError("The Dryad archive had no usable bird colors")
    with output.open("wb") as file:
        with gzip.GzipFile(filename="", fileobj=file, mode="wb", mtime=0) as compressed:
            with io.TextIOWrapper(compressed, encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream, lineterminator="\n")
                writer.writerow(("scientific_name", "colors", "variants"))
                for name, shares in sorted(tagged.items()):
                    variants = plumage_variants(forms.get(name, {}))
                    writer.writerow((name, ",".join(ranked_colors(shares)),
                                     json.dumps(variants, ensure_ascii=False, separators=(",", ":")) if variants else ""))
    return len(tagged)


def apply_plumage(connection: sqlite3.Connection, data: Path = DATA) -> tuple[int, int]:
    """Fill missing bird colors and apply the detail palettes for named forms."""
    birds = defaultdict(list)
    for taxon_id, name in connection.execute("SELECT id, scientific_name FROM taxon WHERE iconic_group = 'Aves'"):
        birds[scientific_name(name)].append(taxon_id)
    rows = []
    variants = []
    with gzip.open(data, "rt", encoding="utf-8", newline="") as file:
        for row in csv.DictReader(file):
            ids = birds.get(row["scientific_name"], [])
            if len(ids) == 1:
                taxon_id = ids[0]
                rows.append((taxon_id, row["colors"], SOURCE))
                if row["variants"]:
                    variants.extend((taxon_id, i, sex or None, morph or None, ",".join(colors))
                                    for i, (sex, morph, colors) in enumerate(json.loads(row["variants"])))
    result = connection.executemany("""
        INSERT INTO taxon_trait(taxon_id, colors, sources) VALUES (?, ?, ?)
        ON CONFLICT(taxon_id) DO UPDATE SET
            colors = excluded.colors,
            sources = CASE WHEN COALESCE(taxon_trait.sources, '') = '' THEN excluded.sources
                           ELSE taxon_trait.sources || ',' || excluded.sources END
        WHERE COALESCE(taxon_trait.colors, '') = ''
        """, rows)
    connection.execute("""
        CREATE TABLE IF NOT EXISTS taxon_plumage(
            taxon_id INTEGER NOT NULL,
            position INTEGER NOT NULL,
            sex TEXT,
            morph TEXT,
            colors TEXT NOT NULL,
            PRIMARY KEY(taxon_id, position)
        ) WITHOUT ROWID
        """)
    connection.execute("DELETE FROM taxon_plumage")
    connection.executemany("INSERT INTO taxon_plumage VALUES (?, ?, ?, ?, ?)", variants)
    return result.rowcount, len({variant[0] for variant in variants})


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_command = commands.add_parser("prepare", help="Generate the compact source from Data_S1.zip")
    prepare_command.add_argument("archive", type=Path)
    prepare_command.add_argument("--output", type=Path, default=DATA)
    apply_command = commands.add_parser("apply", help="Update plumage in an existing catalog")
    apply_command.add_argument("database", type=Path)
    args = parser.parse_args()
    if args.command == "prepare":
        print(f"Wrote colors for {prepare(args.archive, args.output):,} source species")
    else:
        database = args.database.resolve().as_uri() + "?mode=rw"
        with sqlite3.connect(database, uri=True) as connection:
            colors, variants = apply_plumage(connection)
            print(f"Added missing colors to {colors:,} birds and wrote plumage details for {variants:,} birds")


if __name__ == "__main__":
    main()
