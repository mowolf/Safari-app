#!/usr/bin/env python3
"""Rebuilds the range shapes of an existing ranges file (AnimalRanges.sqlite or
PlantRanges.sqlite) from iNaturalist geomodel GeoPackages, without rebuilding the catalog.

Why: every geomodel version drops the big piece of a few hundred near-global ranges,
apparently the polygon that crosses the antimeridian (Eurasia + North America through
the Bering Strait). What is left are the southern and island pieces: in 2.35 the house
sparrow had no Europe, Asia or Americas; in 2.36 it is fine but the fly agaric lost
Europe and North America, which 2.35 has. Which species are hit changes between versions.

The data is lost upstream (the GeoPackage geometry itself lacks the piece; the leftover
pieces still reach ±180° and the far north), and for some species every version is
broken, e.g. the common cuckoo has only Africa, Arabia and a few islands in 2.34-2.36.

Choosing a shape per species:
- If its newest shape does not span the whole longitude range, it is kept: the leftovers
  of a broken shape always still touch ±180°. Regional species are not judged, because
  their observations can sit mostly outside the range (US observers of a mostly Mexican
  lizard).
- Otherwise each version is scored with the catalog's country lists (region_taxon),
  which are fine: they also count countries with iNaturalist observations and keep the
  count per country. The score is the share of the species' observations in countries
  the shape really overlaps: at least 3 % of the country or 250,000 km², or half of the
  shape's land (island species). Broken leftovers overlap their main country by 1 % at
  most (a sliver of Chukotka doesn't cover Russia); correct shapes by 4 % or more (acorn
  woodpecker, blue crab in the US). Mostly-marine shapes are not scored.
- The first version in the order given that scores within --tolerance of the best is
  used. If even the best score is below --min-coverage, the shape is dropped: the app
  then uses the country list, as for every species without a range map, instead of
  drawing a wrong map.

Only taxa of the catalog are written. Same encoding as build_database.py (repair_polar +
encode_range).

    python3 update_ranges.py animals ../AnimalGuide/Resources/AnimalGuide.sqlite \\
        ../AnimalGuide/Resources/AnimalRanges.sqlite --versions 2.36 2.35 2.34 --cache .cache/ranges
    (same with plants, PlantGuide.sqlite, PlantRanges.sqlite)

GeoPackages are kept in <cache>/<version>/.
"""
import argparse, json, multiprocessing, sqlite3, urllib.request
from pathlib import Path

import numpy as np
import pyogrio
import shapely

from build_database import (COUNTRIES_URL, KINGDOMS, RANGE_QUANTUM, download, encode_range, km2,
                            load_countries, log, range_archive_names, repair_polar)

BASE = "https://inaturalist-open-data.s3.us-east-1.amazonaws.com/geomodel/geopackages"


_COUNTRIES = None  # (tree, km² per country), shared with the workers via fork


def _encode_chunk(args):
    """{taxon id: (coverage of the observations or None, encoded shape, spans ±180°)}"""
    wkb, ids, listed = args
    tree, country_km2 = _COUNTRIES
    out = {}
    for tid, geom, countries in zip(ids, shapely.from_wkb(wkb), listed):
        geom = shapely.make_valid(repair_polar(geom))
        encoded = encode_range(geom)
        if not encoded:
            continue
        coverage = None
        indices, observations = countries
        if observations.sum() > 0:
            near = tree.query(geom, predicate="intersects")
            overlap = km2(shapely.intersection(geom, tree.geometries[near])) if len(near) else np.zeros(0)
            land = overlap.sum()
            # Mostly-marine ranges (seabirds, penguins) only touch coasts: not scored.
            if land >= 0.3 * km2([geom])[0]:
                real = set(near[(overlap >= 0.03 * country_km2[near]) | (overlap >= 250_000)
                                | (overlap >= 0.5 * land)].tolist())
                inside = np.array([i in real for i in indices])
                coverage = float(observations[inside].sum() / observations.sum())
        # Raw bounds: simplification drops the slivers at ±180° that give a broken shape away.
        minx, _, maxx, _ = geom.bounds
        out[int(tid)] = (coverage, encoded, maxx - minx >= 359)
    return out


def read_version(version: str, groups, taxa: dict, cache: Path, pool) -> tuple[str, dict]:
    base = f"{BASE}/{version}"
    req = urllib.request.Request(f"{base}/metadata.json", headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
    metadata = json.load(urllib.request.urlopen(req))
    shapes = {}
    for name in range_archive_names(metadata, groups):
        gpkg = download(f"{base}/{name}", cache / version / name)
        df = pyogrio.read_dataframe(gpkg, columns=["taxon_id"])
        keep = df["taxon_id"].isin(taxa).to_numpy()
        ids = df["taxon_id"].to_numpy()[keep]
        wkb = shapely.to_wkb(df.geometry.values[keep])
        listed = [taxa[int(t)] for t in ids]
        jobs = [(wkb[i:i + 100], ids[i:i + 100], listed[i:i + 100]) for i in range(0, len(ids), 100)]
        for part in pool.imap_unordered(_encode_chunk, jobs):
            shapes.update(part)
    log(f"  {version}: {len(shapes)} catalog ranges")
    return str(metadata.get("version", version)), shapes


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("kingdom", choices=sorted(KINGDOMS))
    p.add_argument("catalog", type=Path, help="AnimalGuide.sqlite or PlantGuide.sqlite")
    p.add_argument("ranges", type=Path, help="the ranges file to update in place")
    p.add_argument("--versions", nargs="+", required=True, help="geomodel versions, preferred first")
    p.add_argument("--tolerance", type=float, default=0.1,
                   help="how much lower than the best version's coverage a preferred version may score")
    p.add_argument("--min-coverage", type=float, default=0.3,
                   help="drop the shape if no version overlaps the countries of this share of the observations")
    p.add_argument("--cache", type=Path, required=True)
    a = p.parse_args()

    global _COUNTRIES
    regions, geoms = load_countries(download(COUNTRIES_URL, a.cache / "ne_10m_admin_0_countries.zip"), 0.01)
    _COUNTRIES = (shapely.STRtree(geoms), km2(geoms))
    index = {r["id"]: i for i, r in enumerate(regions)}
    catalog = sqlite3.connect(a.catalog)
    taxa = {tid: [] for (tid,) in catalog.execute("SELECT id FROM taxon")}
    for tid, key, n in catalog.execute("SELECT rt.taxon_id, r.id, rt.observation_count FROM region_taxon rt "
                                       "JOIN region r ON r.key = rt.region_key WHERE r.kind = 'country'"):
        if key in index and tid in taxa:
            taxa[tid].append((index[key], n or 0))
    taxa = {tid: (np.array([i for i, _ in c], dtype=np.int64), np.array([n for _, n in c], dtype=np.float64))
            for tid, c in taxa.items()}
    log(f"{len(taxa)} taxa in {a.catalog.name}")
    with multiprocessing.get_context("fork").Pool() as pool:
        versions = [read_version(v, KINGDOMS[a.kingdom]["groups"], taxa, a.cache, pool) for v in a.versions]

    chosen, picked_from, dropped = {}, {}, []
    for tid in set().union(*(shapes.keys() for _, shapes in versions)):
        # Only a shape that reaches the antimeridian can have lost the piece crossing it.
        newest = next((version, shapes[tid]) for version, shapes in versions if tid in shapes)
        if not newest[1][2]:
            chosen[tid] = newest[1][1]
            picked_from[tid] = newest[0]
            continue
        scores = [shapes[tid][0] for _, shapes in versions if tid in shapes and shapes[tid][0] is not None]
        best = max(scores, default=None)
        if best is not None and best < a.min_coverage:
            dropped.append(tid)
            continue
        for version, shapes in versions:
            if tid in shapes and (best is None or shapes[tid][0] is None or shapes[tid][0] >= best - a.tolerance):
                chosen[tid] = shapes[tid][1]
                picked_from[tid] = version
                break
    for version, _ in versions:
        log(f"  {sum(v == version for v in picked_from.values())} shapes from {version}")
    fallback = [tid for tid, v in picked_from.items() if v != versions[0][0] and tid in versions[0][1]]
    log(f"  {len(fallback)} taxa use an older version, e.g. {sorted(fallback)[:10]}")
    log(f"  {len(dropped)} taxa dropped (no version covers their countries), e.g. {sorted(dropped)[:10]}")

    db = sqlite3.connect(a.ranges)
    old = {tid for (tid,) in db.execute("SELECT taxon_id FROM taxon_range")}
    db.execute("DELETE FROM taxon_range WHERE taxon_id IN (SELECT value FROM json_each(?))",
               (json.dumps(sorted(chosen.keys() | set(dropped))),))
    db.executemany("INSERT INTO taxon_range VALUES (?,?,?,?,?,?)",
                   ((tid, *bounds, blob) for tid, (bounds, blob) in sorted(chosen.items())))
    db.execute("INSERT OR REPLACE INTO meta VALUES ('geomodel_version', ?)",
               ("+".join(v for v, _ in versions),))
    db.execute("INSERT OR REPLACE INTO meta VALUES ('quantum', ?)", (str(RANGE_QUANTUM),))
    db.commit()
    db.execute("VACUUM")
    db.close()
    log(f"Wrote {len(chosen)} ranges ({len(chosen.keys() - old)} new), dropped {len(old & set(dropped))}; "
        f"kept {len(old - chosen.keys() - set(dropped))} old ones without a range in these versions")


if __name__ == "__main__":
    main()
