#!/usr/bin/env python3
"""Prepare and apply butterfly wingspans from the CC0 LepTraits 1.0 release."""

import argparse
import csv
import gzip
import io
import sqlite3
import zipfile
from collections import defaultdict
from pathlib import Path
from statistics import median


DATA = Path(__file__).with_name("leptraits_wingspans.csv.gz")
SOURCE = "LepTraits 1.0"


def prepare(archive: Path, output: Path) -> int:
    """Summarize published adult wingspan measurements in centimeters."""
    measurements = defaultdict(lambda: defaultdict(set))
    with zipfile.ZipFile(archive) as bundle:
        with bundle.open("LepTraits/consensus/consensus.csv") as file:
            species = {row["Species"].strip() for row in csv.DictReader(io.TextIOWrapper(file, encoding="utf-8-sig"))}
        with bundle.open("LepTraits/records/records.csv") as file:
            rows = csv.DictReader(io.TextIOWrapper(file, encoding="utf-8-sig", newline=""))
            wingspan_fields = [key for key in rows.fieldnames if key.startswith("WingSpan")]
            for row in rows:
                name = f"{row['Genus'].strip()} {row['Species'].strip()}"
                if name not in species:
                    continue
                bounds = [float(row[key]) for key in wingspan_fields if row[key] not in ("", "NA")]
                bounds = tuple(value for value in bounds if 0.5 <= value <= 30)
                if bounds:
                    measurements[name][row["Book"]].add(bounds)

    wingspans = {}
    for name, publications in measurements.items():
        estimates = sorted(median(value for bounds in records for value in bounds)
                           for records in publications.values())
        # Two sharply conflicting sources give no reliable typical wingspan.
        if len(estimates) == 2 and estimates[1] > 2 * estimates[0]:
            continue
        wingspans[name] = round(median(estimates), 3)
    if not wingspans:
        raise ValueError("The LepTraits archive had no usable wingspans")

    with output.open("wb") as file:
        with gzip.GzipFile(filename="", fileobj=file, mode="wb", mtime=0) as compressed:
            with io.TextIOWrapper(compressed, encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream, lineterminator="\n")
                writer.writerow(("scientific_name", "wingspan_cm"))
                writer.writerows(sorted(wingspans.items()))
    return len(wingspans)


def apply_wingspans(connection: sqlite3.Connection, data: Path = DATA) -> int:
    """Fill missing wingspans with unambiguous scientific-name matches."""
    with gzip.open(data, "rt", encoding="utf-8", newline="") as file:
        wingspans = {row["scientific_name"]: float(row["wingspan_cm"]) for row in csv.DictReader(file)}
    butterflies = connection.execute("""
        SELECT scientific_name, MIN(id)
        FROM taxon
        WHERE iconic_group = 'Insecta' AND "order" = 'Lepidoptera'
        GROUP BY scientific_name HAVING COUNT(*) = 1
        """)
    matches = [(taxon_id, wingspans[name], SOURCE) for name, taxon_id in butterflies if name in wingspans]
    result = connection.executemany("""
        INSERT INTO taxon_trait(taxon_id, wingspan_cm, sources) VALUES (?, ?, ?)
        ON CONFLICT(taxon_id) DO UPDATE SET
            wingspan_cm = excluded.wingspan_cm,
            sources = CASE WHEN COALESCE(taxon_trait.sources, '') = '' THEN excluded.sources
                           ELSE taxon_trait.sources || ',' || excluded.sources END
        WHERE taxon_trait.wingspan_cm IS NULL
        """, matches)
    return result.rowcount


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prepare_command = commands.add_parser("prepare", help="Generate the compact source from LepTraits.zip")
    prepare_command.add_argument("archive", type=Path)
    prepare_command.add_argument("--output", type=Path, default=DATA)
    apply_command = commands.add_parser("apply", help="Fill missing wingspans in an existing catalog")
    apply_command.add_argument("database", type=Path)
    args = parser.parse_args()
    if args.command == "prepare":
        print(f"Wrote wingspans for {prepare(args.archive, args.output):,} source species")
    else:
        database = args.database.resolve().as_uri() + "?mode=rw"
        with sqlite3.connect(database, uri=True) as connection:
            print(f"Added wingspans to {apply_wingspans(connection):,} catalog butterflies")


if __name__ == "__main__":
    main()
