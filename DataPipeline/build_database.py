#!/usr/bin/env python3
"""
Build the Animal Guide database from iNaturalist open data.

Inputs (downloaded automatically into --cache-dir unless already present):
  * iNaturalist taxonomy Darwin Core Archive
      https://www.inaturalist.org/taxa/inaturalist-taxonomy.dwca.zip
  * iNaturalist open range maps (geomodel GeoPackages, see
      https://www.inaturalist.org/pages/range_maps), listed in
      https://inaturalist-open-data.s3.us-east-1.amazonaws.com/geomodel/geopackages/latest/metadata.json
  * Natural Earth 1:10m admin-0 countries (public domain) for region polygons.

Output: a single SQLite file (default ../AnimalGuide/Resources/AnimalGuide.sqlite)
with the schema described in DataPipeline/README.md.

Usage:
  pip install -r requirements.txt
  python3 build_database.py                       # all animal groups
  python3 build_database.py --groups Mammalia,Aves,Reptilia,Amphibia
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import multiprocessing
import os
import re
import sqlite3
import sys
import time
import urllib.request
import zipfile
from collections import defaultdict
from pathlib import Path

import numpy as np
import pyogrio
import shapely

TAXONOMY_URL = "https://www.inaturalist.org/taxa/inaturalist-taxonomy.dwca.zip"
RANGE_BASE = "https://inaturalist-open-data.s3.us-east-1.amazonaws.com/geomodel/geopackages/latest"
COUNTRIES_URL = "https://naciscdn.org/naturalearth/10m/cultural/ne_10m_admin_0_countries.zip"

# Range-map collections that belong to the animal kingdom.
ANIMAL_GROUPS = [
    "Mammalia", "Aves", "Reptilia", "Amphibia", "Actinopterygii",
    "Insecta", "Arachnida", "Mollusca", "OtherAnimalia",
]

DEFAULT_LANGUAGES = "en,de,fr,es,it,nl,pt"

csv.field_size_limit(sys.maxsize)


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def download(url: str, dest: Path) -> Path:
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    log(f"Downloading {url}")
    tmp = dest.with_suffix(dest.suffix + ".part")
    req = urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
    with urllib.request.urlopen(req) as resp, open(tmp, "wb") as fh:
        while chunk := resp.read(1 << 20):
            fh.write(chunk)
    tmp.rename(dest)
    return dest


def range_archive_names(metadata: dict, groups: list[str]) -> list[str]:
    """Files are named iNaturalist_geomodel_<Group>.gpkg when a collection has a
    single archive, and iNaturalist_geomodel_<Group>_<1..n>.gpkg otherwise."""
    names = []
    collections = metadata["collections"]
    for group in groups:
        if group not in collections:
            log(f"WARNING: range collection {group!r} not in metadata, skipping")
            continue
        n = int(collections[group]["archives"])
        if n == 1:
            names.append(f"iNaturalist_geomodel_{group}.gpkg")
        else:
            names.extend(f"iNaturalist_geomodel_{group}_{i}.gpkg" for i in range(1, n + 1))
    return names


# --------------------------------------------------------------------------- regions

def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def load_countries(path: Path, simplify_tolerance: float):
    df = pyogrio.read_dataframe(f"/vsizip/{path}/ne_10m_admin_0_countries.shp")
    regions = []
    geoms = []
    index: dict[str, int] = {}
    for row in df.itertuples(index=False):
        iso2 = row.ISO_A2_EH if row.ISO_A2_EH and row.ISO_A2_EH != "-99" else None
        code = iso2 or row.ADM0_A3
        if row.CONTINENT == "Antarctica" and code != "AQ":
            continue
        geom = shapely.make_valid(row.geometry)
        if simplify_tolerance > 0:
            geom = shapely.simplify(geom, simplify_tolerance, preserve_topology=True)
        if code in index:  # a few territories share an ISO code; merge them
            geoms[index[code]] = shapely.union(geoms[index[code]], geom)
            continue
        index[code] = len(regions)
        regions.append({
            "id": f"country:{code}",
            "kind": "country",
            "name": row.NAME_EN or row.NAME,
            "iso_code": iso2,
            "continent": row.CONTINENT,
            "subregion": row.SUBREGION,
            "label_lat": float(row.LABEL_Y),
            "label_lon": float(row.LABEL_X),
        })
        geoms.append(geom)
    return regions, np.array(geoms, dtype=object)


# --------------------------------------------------------------------------- taxonomy

def taxon_id_from(value: str) -> int | None:
    m = re.search(r"(\d+)$", value or "")
    return int(m.group(1)) if m else None


def load_taxa(dwca: Path, wanted: set[int]) -> dict[int, dict]:
    log("Reading taxa.csv")
    taxa = {}
    with zipfile.ZipFile(dwca) as zf, zf.open("taxa.csv") as raw:
        reader = csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8"))
        for row in reader:
            tid = taxon_id_from(row["id"]) or taxon_id_from(row["taxonID"])
            if tid not in wanted or row["kingdom"] != "Animalia":
                continue
            taxa[tid] = {
                "id": tid,
                "scientific_name": row["scientificName"],
                "rank": row["taxonRank"],
                "phylum": row["phylum"] or None,
                "class": row["class"] or None,
                "order": row["order"] or None,
                "family": row["family"] or None,
                "genus": row["genus"] or None,
            }
    return taxa


def load_vernacular(dwca: Path, wanted: set[int], languages: set[str]):
    """Returns {(taxon_id, lang): [names...]} preserving the archive order
    (iNaturalist lists the preferred name first)."""
    names: dict[tuple[int, str], list[str]] = defaultdict(list)
    with zipfile.ZipFile(dwca) as zf:
        files = [n for n in zf.namelist() if n.startswith("VernacularNames-")]
        for name in files:
            with zf.open(name) as raw:
                reader = csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8"))
                for row in reader:
                    lang = (row.get("language") or "").strip().lower()
                    if lang not in languages:
                        break  # each file holds a single language
                    tid = taxon_id_from(row["id"])
                    if tid not in wanted:
                        continue
                    if (row.get("lexicon") or "").lower().startswith("scientific"):
                        continue
                    vn = (row.get("vernacularName") or "").strip()
                    lst = names[(tid, lang)]
                    if vn and vn not in lst:
                        lst.append(vn)
    return names


# --------------------------------------------------------------------------- range x region

_COUNTRIES = None  # (geoms, km2 per deg2, area_km2, tree) shared with workers via fork
KM2_PER_DEG2_AT_EQUATOR = 12364.0
WORLD_DEG2 = 360.0 * 180.0


def _overlap_chunk(args):
    wkb, taxon_ids, min_fraction, min_area_km2, min_range_share = args
    geoms, km2_per_deg2, area_km2, tree = _COUNTRIES
    g = shapely.make_valid(shapely.from_wkb(wkb))
    shapely.prepare(g)
    ri, ci = tree.query(g, predicate="intersects")
    if len(ri) == 0:
        return []
    keep = shapely.contains(g[ri], geoms[ci])          # range covers the whole country
    rest = ~keep
    if rest.any():
        r, c = ri[rest], ci[rest]
        inter_deg2 = shapely.area(shapely.intersection(g[r], geoms[c]))
        inter_km2 = inter_deg2 * km2_per_deg2[c]
        keep[rest] = (
            (inter_km2 >= area_km2[c] * min_fraction)     # covers a decent share of the country
            | (inter_km2 >= min_area_km2)                 # large absolute overlap (big countries)
            | (inter_deg2 >= shapely.area(g[r]) * min_range_share)  # small-range / endemic species
        )
    return [(int(taxon_ids[r]), int(c)) for r, c in zip(ri[keep], ci[keep])]


def intersect_ranges(gpkg: Path, pool, args, group: str):
    """Return range metadata and (taxon_id, country_index) pairs. A taxon counts
    as present in a country when its range covers a meaningful share of the
    country, a large absolute area, or a large share of the range itself. This
    drops H3 cells of a neighbouring country's range that only bleed over a border."""
    df = pyogrio.read_dataframe(gpkg)
    # A handful of ranges are broken (pole/antimeridian wrap) and cover nearly
    # the whole globe, oceans included. They would appear in every country.
    area = shapely.area(df.geometry.values)
    broken = area > WORLD_DEG2 * args.max_range_share
    if broken.any():
        log(f"  skipping {int(broken.sum())} near-global ranges: {', '.join(df.name[broken].tolist())}")
        df = df[~broken]
    meta = {int(r.taxon_id): {"range_name": r.name, "range_rank": r.rank,
                              "iconic": r.iconic_taxon_name, "group": group}
            for r in df[["taxon_id", "name", "rank", "iconic_taxon_name"]].itertuples(index=False)}
    wkb = shapely.to_wkb(df.geometry.values)
    ids = df["taxon_id"].to_numpy()
    chunk = 100
    jobs = [(wkb[i:i + chunk], ids[i:i + chunk], args.min_fraction, args.min_area_km2, args.min_range_share)
            for i in range(0, len(ids), chunk)]
    pairs = []
    for result in pool.imap_unordered(_overlap_chunk, jobs):
        pairs.extend(result)
    return meta, pairs


# --------------------------------------------------------------------------- output

SCHEMA = """
PRAGMA journal_mode = OFF;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE taxon (
    id INTEGER PRIMARY KEY,
    scientific_name TEXT NOT NULL,
    common_name TEXT,               -- preferred English name
    rank TEXT,
    iconic_group TEXT NOT NULL,     -- range-map collection, e.g. Mammalia / Aves
    phylum TEXT, class TEXT, "order" TEXT, family TEXT, genus TEXT,
    region_count INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE vernacular_name (
    taxon_id INTEGER NOT NULL,
    language TEXT NOT NULL,
    name TEXT NOT NULL,             -- preferred name for that language
    PRIMARY KEY (taxon_id, language)
) WITHOUT ROWID;
CREATE TABLE region (
    key INTEGER PRIMARY KEY,        -- compact key used by region_taxon
    id TEXT NOT NULL UNIQUE,        -- country:KE, subregion:eastern-africa, continent:africa
    kind TEXT NOT NULL,             -- country | subregion | continent
    name TEXT NOT NULL,
    iso_code TEXT,
    continent TEXT,
    subregion TEXT,
    parent_id TEXT,
    label_lat REAL, label_lon REAL,
    taxon_count INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE region_taxon (
    region_key INTEGER NOT NULL REFERENCES region(key),
    taxon_id INTEGER NOT NULL,
    PRIMARY KEY (region_key, taxon_id)
) WITHOUT ROWID;
"""


def write_database(out: Path, regions, taxa, vernacular, pairs, languages, info):
    if out.exists():
        out.unlink()
    out.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(out)
    db.executescript(SCHEMA)

    # Aggregate countries into UN subregions and continents.
    by_region: dict[str, set[int]] = defaultdict(set)
    for tid, ci in pairs:
        if tid in taxa:
            by_region[regions[ci]["id"]].add(tid)
    all_regions = list(regions)
    seen_parents = {}
    for r in regions:
        cont_id = f"continent:{slug(r['continent'])}"
        sub_id = f"subregion:{slug(r['subregion'])}"
        r["parent_id"] = sub_id
        seen_parents.setdefault(sub_id, {"id": sub_id, "kind": "subregion", "name": r["subregion"],
                                         "iso_code": None, "continent": r["continent"],
                                         "subregion": r["subregion"], "parent_id": cont_id,
                                         "label_lat": None, "label_lon": None})
        seen_parents.setdefault(cont_id, {"id": cont_id, "kind": "continent", "name": r["continent"],
                                          "iso_code": None, "continent": r["continent"],
                                          "subregion": None, "parent_id": None,
                                          "label_lat": None, "label_lon": None})
        by_region[sub_id] |= by_region[r["id"]]
        by_region[cont_id] |= by_region[r["id"]]
    all_regions.extend(seen_parents.values())

    region_key = {r["id"]: key for key, r in enumerate(all_regions, start=1)}
    db.executemany(
        "INSERT INTO region VALUES (:key,:id,:kind,:name,:iso_code,:continent,:subregion,:parent_id,"
        ":label_lat,:label_lon,:taxon_count)",
        [{**r, "key": region_key[r["id"]], "taxon_count": len(by_region.get(r["id"], ()))} for r in all_regions],
    )

    region_count = defaultdict(int)
    for r in regions:
        for tid in by_region.get(r["id"], ()):
            region_count[tid] += 1

    used = {tid for tids in by_region.values() for tid in tids}
    rows = []
    for tid in sorted(used):
        t = taxa[tid]
        en = vernacular.get((tid, "en"))
        rows.append((tid, t["scientific_name"], en[0] if en else None, t["rank"], t["group"],
                     t["phylum"], t["class"], t["order"], t["family"], t["genus"], region_count[tid]))
    db.executemany("INSERT INTO taxon VALUES (?,?,?,?,?,?,?,?,?,?,?)", rows)
    db.executemany(
        "INSERT INTO vernacular_name VALUES (?,?,?)",
        [(tid, lang, names[0]) for (tid, lang), names in vernacular.items() if tid in used and lang != "en"],
    )
    db.executemany(
        "INSERT INTO region_taxon VALUES (?,?)",
        ((region_key[rid], tid) for rid, tids in sorted(by_region.items()) for tid in sorted(tids)),
    )
    db.executescript("""
        CREATE INDEX region_taxon_by_taxon ON region_taxon(taxon_id);
    """)
    for k, v in {**info, "languages": ",".join(sorted(languages)),
                 "taxa": str(len(rows)), "regions": str(len(all_regions))}.items():
        db.execute("INSERT INTO meta VALUES (?,?)", (k, v))
    db.commit()
    db.execute("VACUUM")
    db.close()
    return len(rows), len(all_regions)


def main() -> None:
    here = Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--cache-dir", type=Path, default=here / ".cache")
    p.add_argument("--output", type=Path, default=here.parent / "AnimalGuide" / "Resources" / "AnimalGuide.sqlite")
    p.add_argument("--groups", default=",".join(ANIMAL_GROUPS),
                   help=f"Comma separated range collections (default: {','.join(ANIMAL_GROUPS)})")
    p.add_argument("--languages", default=DEFAULT_LANGUAGES, help="Vernacular name languages to keep")
    p.add_argument("--min-fraction", type=float, default=0.05,
                   help="Present if the range covers at least this share of a country")
    p.add_argument("--min-area-km2", type=float, default=10000,
                   help="... or overlaps the country by at least this many km²")
    p.add_argument("--min-range-share", type=float, default=0.25,
                   help="... or at least this share of the whole range lies in the country")
    p.add_argument("--max-range-share", type=float, default=0.5,
                   help="Skip broken ranges covering more than this share of the globe")
    p.add_argument("--ranks", default="species",
                   help="Taxon ranks to keep (comma separated, empty = all). Range maps also exist for genera etc.")
    p.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="Worker processes")
    p.add_argument("--simplify", type=float, default=0.05, help="Country polygon simplification (degrees)")
    args = p.parse_args()

    groups = [g.strip() for g in args.groups.split(",") if g.strip()]
    languages = {l.strip().lower() for l in args.languages.split(",")} | {"en"}
    cache = args.cache_dir

    metadata = json.loads(download(f"{RANGE_BASE}/metadata.json", cache / "metadata.json").read_text())
    dwca = download(TAXONOMY_URL, cache / "inaturalist-taxonomy.dwca.zip")
    countries_zip = download(COUNTRIES_URL, cache / "ne_10m_admin_0_countries.zip")

    global _COUNTRIES
    regions, country_geoms = load_countries(countries_zip, args.simplify)
    shapely.prepare(country_geoms)
    lat = shapely.get_y(shapely.centroid(country_geoms))
    km2_per_deg2 = KM2_PER_DEG2_AT_EQUATOR * np.cos(np.radians(lat))
    _COUNTRIES = (country_geoms, km2_per_deg2, shapely.area(country_geoms) * km2_per_deg2,
                  shapely.STRtree(country_geoms))
    log(f"Loaded {len(regions)} countries")
    pool = multiprocessing.get_context("fork").Pool(args.jobs)

    range_meta: dict[int, dict] = {}
    pairs: list[tuple[int, int]] = []
    for name in range_archive_names(metadata, groups):
        gpkg = download(f"{RANGE_BASE}/{name}", cache / "ranges" / name)
        group = re.match(r"iNaturalist_geomodel_(.+?)(?:_\d+)?\.gpkg", name).group(1)
        log(f"Intersecting {name}")
        meta, p_ = intersect_ranges(gpkg, pool, args, group)
        range_meta.update(meta)
        pairs.extend(p_)
        log(f"  {len(meta)} ranges -> {len(p_)} taxon/country pairs")

    pool.close()
    ranks = {r.strip() for r in args.ranks.split(",") if r.strip()}
    taxa = {tid: t for tid, t in load_taxa(dwca, set(range_meta)).items() if not ranks or t["rank"] in ranks}
    for tid, t in taxa.items():
        t["group"] = range_meta[tid]["group"]
    log(f"Kept {len(taxa)} of {len(range_meta)} range taxa (ranks: {', '.join(sorted(ranks)) or 'all'})")
    log("Reading vernacular names")
    vernacular = load_vernacular(dwca, set(taxa), languages)

    n_taxa, n_regions = write_database(
        args.output, regions, taxa, vernacular, pairs, languages,
        {"geomodel_version": str(metadata.get("version")), "built_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
         "groups": ",".join(groups)},
    )
    log(f"Wrote {args.output} ({args.output.stat().st_size / 1e6:.1f} MB): {n_taxa} taxa, {n_regions} regions")


if __name__ == "__main__":
    main()
