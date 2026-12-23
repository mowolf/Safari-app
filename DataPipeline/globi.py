#!/usr/bin/env python3
"""Who eats whom, which flowers an insect visits, and what lives on what, from Global Biotic
Interactions (GloBI, CC0; records from about 450 datasets: iNaturalist observations, museum
collections, diet and pollination studies).

    python3 DataPipeline/globi.py AnimalGuide/Resources/AnimalGuide.sqlite \\
        AnimalGuide/Resources/PlantGuide.sqlite

Reads `interactions.parquet` from the GloBI data release on Zenodo (concept record 3950589,
2.4 GB, downloaded to `.cache/globi/`). Keeps records between two species of the app's
catalogs (matched on the species name) of these types; records the wrong way round are swapped or
dropped (see `direction`):

    eats, preysOn                                  -> eats / eaten_by
    pollinates, visitsFlowersOf                    -> visits_flowers / flowers_visited_by
    hasHost, parasiteOf, ectoparasiteOf,
    endoparasiteOf, parasitoidOf, pathogenOf       -> lives_on / host_of

Each catalog gets `taxon_interaction(taxon_id, relation, partner_id, partner_kingdom,
records)` in its companion file (`AnimalFoodWeb.sqlite`, `PlantFoodWeb.sqlite`, which keeps
the catalogs under GitHub's 100 MB limit), both directions, the `--top` partners per species and relation with the most
records (ties: partners observed more on iNaturalist first). Run it after both catalogs are
built; it replaces the table.
"""

import argparse
import sqlite3
import urllib.request
from collections import defaultdict
from pathlib import Path

import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq

from build_database import log
from companions import FOOD_WEB, FOOD_WEB_TABLES, companion_path, move_out

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache" / "globi"
URL = "https://zenodo.org/records/22691479/files/interactions.parquet?download=1"

RELATIONS = {
    "eats": ("eats", "eaten_by"), "preysOn": ("eats", "eaten_by"),
    "pollinates": ("visits_flowers", "flowers_visited_by"), "visitsFlowersOf": ("visits_flowers", "flowers_visited_by"),
    **{name: ("lives_on", "host_of") for name in
       ("hasHost", "parasiteOf", "ectoparasiteOf", "endoparasiteOf", "parasitoidOf", "pathogenOf")},
}


FUNGI = {"Fungi", "Lichens"}
VERTEBRATES = {"Mammalia", "Aves", "Reptilia", "Amphibia", "Actinopterygii"}
CARNIVOROUS_PLANTS = {"Sarraceniaceae", "Droseraceae", "Nepenthaceae", "Lentibulariaceae",
                      "Cephalotaceae", "Byblidaceae", "Drosophyllaceae", "Roridulaceae"}


def direction(relation: str, source: tuple, target: tuple) -> int:
    """1 if the record can be right as it is, -1 if source and target are swapped ("red oak
    has host oak disco", "dog parasite of flea"), 0 if it makes no sense either way.
    Sources and targets are (kingdom, id, observations, iconic group, family)."""
    a, b = source[3], target[3]
    green = source[0] == "plants" and a not in FUNGI
    if relation == "visits_flowers":
        # Also reversed records ("monarch visited by red valerian"): dropped, not swapped.
        return 1 if (source[0], target[0]) == ("animals", "plants") else 0
    if relation == "lives_on":
        if green and target[0] == "animals":
            return 0 if b in VERTEBRATES else -1    # "Ricinus communis" on a bird is a louse
        if green and b in FUNGI:
            return -1
        if a in VERTEBRATES and (b in FUNGI or b in ("Insecta", "Arachnida")):
            return -1
        if a == "Mammalia" and b in VERTEBRATES:
            return 0    # shared viruses, not hosts
    if relation == "eats":
        if green and target[0] == "animals":
            return 1 if source[4] in CARNIVOROUS_PLANTS else -1
        if green:
            return 0
        if a in FUNGI and b == "Mollusca":
            return -1
    return 1


def interactions() -> pa.Table:
    path = CACHE / "interactions.parquet"
    if not path.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        log(f"Downloading {URL} (2.4 GB)")
        part = path.with_suffix(".part")
        with urllib.request.urlopen(URL, timeout=600) as resp, part.open("wb") as out:
            while chunk := resp.read(1 << 20):
                out.write(chunk)
        part.rename(path)
    table = pq.read_table(path, columns=["sourceTaxonSpeciesName", "interactionTypeName", "targetTaxonSpeciesName"],
                          filters=[("interactionTypeName", "in", list(RELATIONS))])
    keep = pc.and_(pc.greater(pc.utf8_length(table["sourceTaxonSpeciesName"]), 0),
                   pc.greater(pc.utf8_length(table["targetTaxonSpeciesName"]), 0))
    table = table.filter(keep)
    return table.group_by(["sourceTaxonSpeciesName", "interactionTypeName", "targetTaxonSpeciesName"]).aggregate(
        [([], "count_all")])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("animals", type=Path)
    parser.add_argument("plants", type=Path)
    parser.add_argument("--top", type=int, default=15)
    args = parser.parse_args()
    paths = {"animals": args.animals, "plants": args.plants}

    catalogs = {"animals": sqlite3.connect(args.animals), "plants": sqlite3.connect(args.plants)}
    taxa: dict[str, tuple] = {}      # name -> (kingdom, id, observations, iconic group, family)
    homonyms = set()    # in both catalogs ("Ficus variegata" is a fig and a sea snail)
    for kingdom, db in catalogs.items():
        for tid, name, observations, group, family in db.execute(
                "SELECT id, scientific_name, observation_count, iconic_group, family FROM taxon WHERE rank = 'species'"):
            if name in taxa and taxa[name][0] != kingdom:
                homonyms.add(name)
            taxa.setdefault(name, (kingdom, tid, observations or 0, group, family))
    for name in homonyms:
        del taxa[name]
    log(f"{len(homonyms)} names in both catalogs left out")

    grouped = interactions()
    log(f"{grouped.num_rows:,} species pairs and types in GloBI")
    directed: dict[tuple[str, tuple, tuple], int] = defaultdict(int)    # (relation, source, target) -> records
    swapped = dropped = 0
    for source, kind, target, count in zip(*(grouped[c].to_pylist() for c in
                                             ("sourceTaxonSpeciesName", "interactionTypeName", "targetTaxonSpeciesName",
                                              "count_all"))):
        a, b = taxa.get(source), taxa.get(target)
        if not a or not b or a[1] == b[1]:
            continue
        relation = RELATIONS[kind][0]
        way = direction(relation, a, b)
        if way == 0:
            dropped += 1
            continue
        if way < 0:
            a, b = b, a
            swapped += 1
        directed[(relation, a, b)] += count
    # Hosts are never mutual, and neither is eating between a fungus and an animal: when both
    # directions are recorded, the one with fewer records is a mistake. Animals do eat each other.
    minority = [(relation, a, b) for (relation, a, b), count in directed.items()
                if (relation == "lives_on" or a[0] != b[0]) and directed.get((relation, b, a), 0) > count]
    for key in minority:
        del directed[key]
    log(f"Directions: {swapped:,} swapped, {dropped:,} impossible, {len(minority):,} contradicted by more records")

    pairs: dict[tuple[int, str, int], list] = {}     # (taxon, relation, partner) -> [kingdoms, records]
    backward = dict(RELATIONS.values())
    for (forward, a, b), count in directed.items():
        for (me, rel, other) in ((a, forward, b), (b, backward[forward], a)):
            pairs[(me[1], rel, other[1])] = [me[0], other[0], other[2], count]
    by_taxon: dict[tuple[int, str], list] = defaultdict(list)
    for (tid, rel, partner), (kingdom, partner_kingdom, observations, records) in pairs.items():
        by_taxon[(tid, rel)].append((records, observations, partner, partner_kingdom, kingdom))

    for kingdom, db in catalogs.items():
        db.execute("DROP TABLE IF EXISTS taxon_interaction")
        db.execute("""CREATE TABLE taxon_interaction (
            taxon_id INTEGER NOT NULL,
            relation TEXT NOT NULL,         -- eats, eaten_by, visits_flowers, flowers_visited_by, lives_on, host_of
            partner_id INTEGER NOT NULL,    -- taxon id in the partner's catalog
            partner_kingdom TEXT NOT NULL,  -- 'animals' or 'plants'
            records INTEGER NOT NULL,       -- GloBI records of this pair
            PRIMARY KEY (taxon_id, relation, partner_id)
        ) WITHOUT ROWID""")
    counts = defaultdict(lambda: defaultdict(int))
    for (tid, rel), partners in by_taxon.items():
        partners.sort(key=lambda p: (-p[0], -p[1]))
        kingdom = partners[0][4]
        rows = [(tid, rel, partner, partner_kingdom, records)
                for records, _, partner, partner_kingdom, _ in partners[:args.top]]
        catalogs[kingdom].executemany("INSERT INTO taxon_interaction VALUES (?,?,?,?,?)", rows)
        counts[kingdom][rel] += 1
    for kingdom, db in catalogs.items():
        db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('interactions', ?)",
                   ("Global Biotic Interactions (GloBI), Zenodo 3950589, CC0",))
        db.commit()
        db.close()
        move_out(paths[kingdom], companion_path(paths[kingdom], FOOD_WEB[kingdom]), FOOD_WEB_TABLES)
        log(f"{kingdom}: species with partners per relation {dict(counts[kingdom])}")


if __name__ == "__main__":
    main()
