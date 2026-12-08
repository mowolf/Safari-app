#!/usr/bin/env python3
"""Prepare and apply color tags from Han et al. (2026), Dryad, CC0."""

import argparse
import csv
import gzip
import io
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


def prepare(archive: Path, output: Path) -> int:
    """Reduce two tables from Dryad's Data_S1.zip to one row per species."""
    species: dict[str, Counter] = defaultdict(Counter)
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
                strongest = species[scientific_name(row["Sci_name"])]
                for color, share in scores.items():
                    minimum = 0.30 if color == "white" else 0.10
                    if share >= minimum:
                        # Preserve colors prominent in either sex or any adult morph.
                        strongest[color] = max(strongest[color], share)

    tagged = {name: shares for name, shares in species.items() if shares}
    if not tagged:
        raise ValueError("The Dryad archive had no usable bird colors")
    with output.open("wb") as file:
        with gzip.GzipFile(filename="", fileobj=file, mode="wb", mtime=0) as compressed:
            with io.TextIOWrapper(compressed, encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream, lineterminator="\n")
                writer.writerow(("scientific_name", "colors"))
                for name, shares in sorted(tagged.items()):
                    colors = sorted(shares, key=lambda color: (-shares[color], color))
                    writer.writerow((name, ",".join(colors)))
    return len(tagged)


def apply_colors(connection: sqlite3.Connection, data: Path = DATA) -> int:
    """Fill missing bird colors in taxon_trait, leaving other fields untouched."""
    birds = defaultdict(list)
    for taxon_id, name in connection.execute("SELECT id, scientific_name FROM taxon WHERE iconic_group = 'Aves'"):
        birds[scientific_name(name)].append(taxon_id)
    with gzip.open(data, "rt", encoding="utf-8", newline="") as file:
        rows = []
        for row in csv.DictReader(file):
            ids = birds.get(row["scientific_name"], [])
            if len(ids) == 1:
                rows.append((ids[0], row["colors"], SOURCE))
    result = connection.executemany("""
        INSERT INTO taxon_trait(taxon_id, colors, sources) VALUES (?, ?, ?)
        ON CONFLICT(taxon_id) DO UPDATE SET
            colors = excluded.colors,
            sources = CASE WHEN COALESCE(taxon_trait.sources, '') = '' THEN excluded.sources
                           ELSE taxon_trait.sources || ',' || excluded.sources END
        WHERE COALESCE(taxon_trait.colors, '') = ''
        """, rows)
    return result.rowcount


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_command = commands.add_parser("prepare", help="Generate the compact source from Data_S1.zip")
    prepare_command.add_argument("archive", type=Path)
    prepare_command.add_argument("--output", type=Path, default=DATA)
    apply_command = commands.add_parser("apply", help="Update colors in an existing catalog")
    apply_command.add_argument("database", type=Path)
    args = parser.parse_args()
    if args.command == "prepare":
        print(f"Wrote colors for {prepare(args.archive, args.output):,} source species")
    else:
        database = args.database.resolve().as_uri() + "?mode=rw"
        with sqlite3.connect(database, uri=True) as connection:
            print(f"Added plumage colors to {apply_colors(connection):,} catalog birds")


if __name__ == "__main__":
    main()
