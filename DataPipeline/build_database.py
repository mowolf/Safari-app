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
import zlib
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

_COUNTRIES = None  # (geoms, tree) shared with workers via fork
WORLD_DEG2 = 360.0 * 180.0
RANGE_QUANTUM = 0.02  # degrees per unit in encoded range shapes (~2 km)


def _varint(out: bytearray, n: int) -> None:
    n = (n << 1) ^ (n >> 63)  # zigzag
    while True:
        byte = n & 0x7F
        n >>= 7
        if n:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return


def encode_range(geom) -> tuple[tuple[float, float, float, float], bytes] | None:
    """Simplify a range for display and encode it compactly.

    Tolerance scales with the range size: continental ranges are simplified to
    ~0.4°, small ranges keep ~0.02-0.05° detail. Encoding (raw DEFLATE):
      varint polygonCount, then per polygon: varint ringCount, then per ring
      (exterior first): varint pointCount, then zigzag-varint deltas of
      (lon, lat) in RANGE_QUANTUM units. Deltas continue across rings."""
    tolerance = min(0.4, max(RANGE_QUANTUM, np.sqrt(shapely.area(geom)) / 30))
    simple = shapely.make_valid(shapely.simplify(geom, tolerance, preserve_topology=True))
    polys = [p for p in shapely.get_parts(simple) if p.geom_type == "Polygon" and not p.is_empty]
    polys += [q for p in shapely.get_parts(simple) if p.geom_type in ("MultiPolygon", "GeometryCollection")
              for q in shapely.get_parts(p) if q.geom_type == "Polygon" and not q.is_empty]
    if not polys:
        return None
    # Drop slivers left over by simplification, but never the whole range.
    large = [p for p in polys if p.area >= tolerance * tolerance * 0.5]
    polys = large or [max(polys, key=lambda p: p.area)]

    out = bytearray()
    _varint(out, len(polys))
    px = py = 0
    for poly in polys:
        rings = [poly.exterior, *poly.interiors]
        _varint(out, len(rings))
        for ring in rings:
            coords = np.round(np.asarray(ring.coords)[:-1] / RANGE_QUANTUM).astype(np.int64)
            _varint(out, len(coords))
            for x, y in coords:
                _varint(out, int(x - px))
                _varint(out, int(y - py))
                px, py = x, y
    compressor = zlib.compressobj(9, zlib.DEFLATED, -15)  # raw DEFLATE, as Apple's .zlib expects
    blob = compressor.compress(bytes(out)) + compressor.flush()
    minx, miny, maxx, maxy = shapely.bounds(shapely.MultiPolygon(polys))
    return (float(minx), float(miny), float(maxx), float(maxy)), blob


def _overlap_chunk(args):
    wkb, taxon_ids = args
    geoms, tree = _COUNTRIES
    g = shapely.make_valid(shapely.from_wkb(wkb))
    shapely.prepare(g)
    # A taxon lives in every country its range touches in any way.
    ri, ci = tree.query(g, predicate="intersects")
    pairs = [(int(taxon_ids[r]), int(c)) for r, c in zip(ri, ci)]
    shapes = {}
    for i, geom in enumerate(g):
        encoded = encode_range(geom)
        if encoded:
            shapes[int(taxon_ids[i])] = encoded
    return pairs, shapes


def intersect_ranges(gpkg: Path, pool, args, group: str):
    """Return range metadata, (taxon_id, country_index) pairs for every country
    a range intersects, and the encoded display shape of every range."""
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
    jobs = [(wkb[i:i + chunk], ids[i:i + chunk]) for i in range(0, len(ids), chunk)]
    pairs, shapes = [], {}
    for p_, s_ in pool.imap_unordered(_overlap_chunk, jobs):
        pairs.extend(p_)
        shapes.update(s_)
    return meta, pairs, shapes


RANGES_SCHEMA = """
PRAGMA journal_mode = OFF;
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE taxon_range (
    taxon_id INTEGER PRIMARY KEY,
    min_lon REAL NOT NULL, min_lat REAL NOT NULL, max_lon REAL NOT NULL, max_lat REAL NOT NULL,
    shape BLOB NOT NULL             -- see encode_range()
);
"""


def write_ranges(out: Path, shapes: dict, taxon_ids, info) -> None:
    if out.exists():
        out.unlink()
    db = sqlite3.connect(out)
    db.executescript(RANGES_SCHEMA)
    db.executemany("INSERT INTO taxon_range VALUES (?,?,?,?,?,?)",
                   ((tid, *shapes[tid][0], shapes[tid][1]) for tid in sorted(taxon_ids) if tid in shapes))
    for k, v in {**info, "quantum": str(RANGE_QUANTUM)}.items():
        db.execute("INSERT INTO meta VALUES (?,?)", (k, v))
    db.commit()
    db.execute("VACUUM")
    db.close()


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
    p.add_argument("--max-range-share", type=float, default=0.5,
                   help="Skip broken ranges covering more than this share of the globe")
    p.add_argument("--ranks", default="species",
                   help="Taxon ranks to keep (comma separated, empty = all). Range maps also exist for genera etc.")
    p.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="Worker processes")
    p.add_argument("--ranges-output", type=Path,
                   default=here.parent / "AnimalGuide" / "Resources" / "AnimalRanges.sqlite")
    p.add_argument("--simplify", type=float, default=0.01, help="Country polygon simplification (degrees)")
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
    _COUNTRIES = (country_geoms, shapely.STRtree(country_geoms))
    log(f"Loaded {len(regions)} countries")
    pool = multiprocessing.get_context("fork").Pool(args.jobs)

    range_meta: dict[int, dict] = {}
    pairs: list[tuple[int, int]] = []
    shapes: dict[int, tuple] = {}
    for name in range_archive_names(metadata, groups):
        gpkg = download(f"{RANGE_BASE}/{name}", cache / "ranges" / name)
        group = re.match(r"iNaturalist_geomodel_(.+?)(?:_\d+)?\.gpkg", name).group(1)
        log(f"Intersecting {name}")
        meta, p_, s_ = intersect_ranges(gpkg, pool, args, group)
        range_meta.update(meta)
        pairs.extend(p_)
        shapes.update(s_)
        log(f"  {len(meta)} ranges -> {len(p_)} taxon/country pairs")

    pool.close()
    ranks = {r.strip() for r in args.ranks.split(",") if r.strip()}
    taxa = {tid: t for tid, t in load_taxa(dwca, set(range_meta)).items() if not ranks or t["rank"] in ranks}
    for tid, t in taxa.items():
        t["group"] = range_meta[tid]["group"]
    log(f"Kept {len(taxa)} of {len(range_meta)} range taxa (ranks: {', '.join(sorted(ranks)) or 'all'})")
    log("Reading vernacular names")
    vernacular = load_vernacular(dwca, set(taxa), languages)

    info = {"geomodel_version": str(metadata.get("version")),
            "built_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "groups": ",".join(groups)}
    n_taxa, n_regions = write_database(args.output, regions, taxa, vernacular, pairs, languages, info)
    log(f"Wrote {args.output} ({args.output.stat().st_size / 1e6:.1f} MB): {n_taxa} taxa, {n_regions} regions")
    write_ranges(args.ranges_output, shapes, {tid for tid, _ in pairs if tid in taxa}, info)
    log(f"Wrote {args.ranges_output} ({args.ranges_output.stat().st_size / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
