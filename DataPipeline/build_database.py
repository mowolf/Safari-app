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
  python3 build_database.py --kingdom plants      # Plants & Fungi catalog (PlantGuide.sqlite)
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
import urllib.parse
import urllib.request
import zipfile
from collections import defaultdict
from pathlib import Path

from companions import NAMES, NAMES_TABLES, companion_path, move_out

import numpy as np
import pyogrio
import shapely

TAXONOMY_URL = "https://www.inaturalist.org/taxa/inaturalist-taxonomy.dwca.zip"
INAT_API = "https://api.inaturalist.org/v1"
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


HIGHER_RANKS = ("class", "order", "family")
RANGE_GROUPS = {"Mammalia", "Aves", "Reptilia", "Amphibia", "Actinopterygii", "Insecta", "Arachnida"}

# The two catalogs the app ships. Each has its own files, so animals and plants stay separate.
KINGDOMS = {
    "animals": {
        "kingdoms": {"Animalia"},
        "groups": ANIMAL_GROUPS,
        "observation_taxa": [1],               # Animalia
        "output": "AnimalGuide.sqlite", "ranges": "AnimalRanges.sqlite", "names": NAMES,
        "domestic": "domestic_animals.tsv",
    },
    "plants": {
        "kingdoms": {"Plantae", "Fungi"},
        "groups": ["Plantae", "Fungi"],
        "observation_taxa": [47126, 47170],    # Plantae, Fungi
        "output": "PlantGuide.sqlite", "ranges": "PlantRanges.sqlite", "names": "PlantNames.sqlite",
        "domestic": None,
    },
}

CONIFER_CLASSES = {"Pinopsida", "Cycadopsida", "Ginkgoopsida", "Gnetopsida"}
FERN_CLASSES = {"Polypodiopsida", "Lycopodiopsida"}
MOSS_PHYLA = {"Bryophyta", "Marchantiophyta", "Anthocerotophyta"}
# Lichen-forming fungi: iNaturalist has no lichen taxon, these classes and orders hold nearly all.
LICHEN_CLASSES = {"Lecanoromycetes", "Lichinomycetes", "Arthoniomycetes", "Candelariomycetes",
                  "Coniocybomycetes"}
LICHEN_ORDERS = {"Verrucariales", "Pyrenulales"}


def plant_group_for(taxon: dict) -> str | None:
    """FloweringPlants, Conifers, Ferns, Mosses, Fungi or Lichens; None for algae."""
    if taxon["kingdom"] == "Fungi":
        if taxon["class"] in LICHEN_CLASSES or taxon["order"] in LICHEN_ORDERS:
            return "Lichens"
        return "Fungi"
    if taxon["class"] in ("Magnoliopsida", "Liliopsida"):
        return "FloweringPlants"
    if taxon["class"] in CONIFER_CLASSES:
        return "Conifers"
    if taxon["class"] in FERN_CLASSES:
        return "Ferns"
    if taxon["phylum"] in MOSS_PHYLA:
        return "Mosses"
    return None


def group_for(taxon: dict) -> str:
    """Range-map collection for a taxon without a range map, from its classification."""
    if taxon["class"] in RANGE_GROUPS:
        return taxon["class"]
    if taxon["phylum"] == "Mollusca":
        return "Mollusca"
    return "OtherAnimalia"


def load_taxa(dwca: Path, wanted: set[int], kingdoms: set[str]) -> tuple[dict[int, dict], dict[tuple[str, str], int]]:
    """Returns the wanted taxa, plus the ids of all classes, orders and families of
    `kingdoms` keyed by (rank, scientific name) for browsing the hierarchy."""
    log("Reading taxa.csv")
    taxa = {}
    higher: dict[tuple[str, str], int] = {}
    with zipfile.ZipFile(dwca) as zf, zf.open("taxa.csv") as raw:
        reader = csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8"))
        for row in reader:
            if row["kingdom"] not in kingdoms:
                continue
            tid = taxon_id_from(row["id"]) or taxon_id_from(row["taxonID"])
            if row["taxonRank"] in HIGHER_RANKS:
                higher.setdefault((row["taxonRank"], row["scientificName"]), tid)
            if tid not in wanted:
                continue
            taxa[tid] = {
                "id": tid,
                "scientific_name": row["scientificName"],
                "rank": row["taxonRank"],
                "kingdom": row["kingdom"],
                "phylum": row["phylum"] or None,
                "class": row["class"] or None,
                "order": row["order"] or None,
                "family": row["family"] or None,
                "genus": row["genus"] or None,
            }
    return taxa, higher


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


def fetch_taxon_info(taxon_ids: set[int], language: str, cache_dir: Path,
                     need_counts: bool = False) -> dict[int, tuple[str | None, int | None]]:
    """(preferred common name, observation count) per taxon from the iNaturalist API.

    The DwC-A lists vernacular names in creation order, without marking the
    preferred one (e.g. Suncus etruscus lists "Madagascan Pygmy Shrew" first).
    `observations_count` (all research/casual observations worldwide) measures how
    commonly an animal is seen. Results are cached in
    <cache>/preferred_names_<lang>.json; only missing ids are requested, 200 per
    call, about one call per second. With need_counts, cached entries without an
    observation count (older cache format) are fetched again."""
    path = cache_dir / f"preferred_names_{language}.json"
    cached: dict = json.loads(path.read_text()) if path.exists() else {}

    def complete(value) -> bool:
        return isinstance(value, list) or (value is None or isinstance(value, str)) and not need_counts

    missing = sorted(t for t in taxon_ids if str(t) not in cached or not complete(cached[str(t)]))
    if missing:
        log(f"Fetching '{language}' names{' and observation counts' if need_counts else ''} "
            f"for {len(missing)} taxa from the iNaturalist API")
    for start in range(0, len(missing), 200):
        batch = missing[start:start + 200]
        url = (f"{INAT_API}/taxa?id={','.join(map(str, batch))}&per_page=200"
               f"&locale={language}&all_names=false")
        for attempt in range(5):
            try:
                req = urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
                with urllib.request.urlopen(req, timeout=60) as resp:
                    results = json.load(resp)["results"]
                break
            except Exception as exc:  # rate limits, timeouts
                wait = 5 * (attempt + 1)
                log(f"  API error ({exc}); retrying in {wait}s")
                time.sleep(wait)
        else:
            raise RuntimeError(f"iNaturalist API keeps failing for {url}")
        for tid in batch:
            cached[str(tid)] = [None, None]
        for taxon in results:
            cached[str(taxon["id"])] = [taxon.get("preferred_common_name"), taxon.get("observations_count")]
        if start // 200 % 20 == 19:
            path.write_text(json.dumps(cached))
            log(f"  {start + len(batch)}/{len(missing)}")
        time.sleep(1.0)
    path.write_text(json.dumps(cached))
    result = {}
    for key, value in cached.items():
        name, count = (value if isinstance(value, list) else (value, None))
        result[int(key)] = (name, count)
    return result


def inat_get(path: str) -> dict:
    """GET an iNaturalist API path with retries and ~1 request per second."""
    url = f"{INAT_API}/{path}"
    for attempt in range(6):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "AnimalGuide-DataPipeline/1.0"})
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = json.load(resp)
            time.sleep(1.0)
            return data
        except Exception as exc:  # rate limits, timeouts
            wait = 10 * (attempt + 1)
            log(f"  API error ({exc}); retrying in {wait}s")
            time.sleep(wait)
    raise RuntimeError(f"iNaturalist API keeps failing for {url}")


def fetch_country_places(regions, cache_dir: Path) -> dict[str, int]:
    """iNaturalist place id (admin level 0) for each country, found via the
    country's label point; cached in <cache>/inat_country_places.json."""
    path = cache_dir / "inat_country_places.json"
    places: dict[str, int | None] = json.loads(path.read_text()) if path.exists() else {}
    missing = [r for r in regions if r["id"] not in places]
    if missing:
        log(f"Looking up iNaturalist places for {len(missing)} countries")
    for r in missing:
        lat, lon = r["label_lat"], r["label_lon"]
        data = inat_get(f"places/nearby?nelat={lat + 0.01}&nelng={lon + 0.01}&swlat={lat}&swlng={lon}&per_page=50")
        countries = [p for p in data["results"].get("standard", []) if p.get("admin_level") == 0]
        places[r["id"]] = countries[0]["id"] if countries else None
        path.write_text(json.dumps(places))
    # Fallback for countries whose label point found nothing (e.g. it lies in the sea):
    # search by name, keeping only country-level (admin level 0) places.
    retried = False
    for r in regions:
        if places.get(r["id"]) or r["id"] in places and r["id"] + ":byname" in places:
            continue
        data = inat_get(f"places/autocomplete?q={urllib.parse.quote(r['name'])}&per_page=20")
        countries = [p for p in data["results"] if p.get("admin_level") == 0]
        exact = [p for p in countries if p.get("name", "").casefold() == r["name"].casefold()]
        match = (exact or countries or [None])[0]
        places[r["id"]] = match["id"] if match else None
        places[r["id"] + ":byname"] = True
        retried = True
    if retried:
        path.write_text(json.dumps(places))
    if resolve_shared_places(regions, places):
        path.write_text(json.dumps(places))
    unmatched = [r["name"] for r in regions if not places.get(r["id"])]
    if unmatched:
        log(f"  no iNaturalist country place for {len(unmatched)}: {', '.join(unmatched[:15])}")
    return {k: v for k, v in places.items() if isinstance(v, int)}


def resolve_shared_places(regions, places: dict) -> list[str]:
    """Gives each place to one region only. A label point inside a small state finds the
    neighbour around it (Vatican City and San Marino found Italy, Monaco France, Macau
    China), and disputed or uninhabited areas find their country (Southern Patagonian Ice
    Field: Argentina), so they got the neighbour's whole species list and counts, and the
    subregion sums counted those twice or three times. The region named like the place keeps
    it (or whose name contains it: "People's Republic of China" keeps "China"); the others take a place with exactly their name at any admin level (Macau, Somaliland,
    Guantanamo Bay Naval Base, Bir Tawil) or none. Returns the region ids that changed."""
    by_place: dict[int, list[dict]] = defaultdict(list)
    for r in regions:
        if isinstance(places.get(r["id"]), int):
            by_place[places[r["id"]]].append(r)
    changed = []
    for place, shared in by_place.items():
        if len(shared) < 2:
            continue
        name = inat_get(f"places/{place}")["results"][0]["name"].casefold()
        keepers = [r for r in shared if r["name"].casefold() == name] or \
                  [r for r in shared if name in r["name"].casefold() or r["name"].casefold() in name]
        if len(keepers) != 1:
            log(f"  place {place} ({name}) is shared by {', '.join(r['id'] for r in shared)}; left as it is")
            continue
        for r in shared:
            if r is keepers[0]:
                continue
            data = inat_get(f"places/autocomplete?q={urllib.parse.quote(r['name'])}&per_page=20")
            own = [p["id"] for p in data["results"] if p.get("name", "").casefold() == r["name"].casefold()]
            places[r["id"]] = own[0] if own else None
            changed.append(r["id"])
    if changed:
        log(f"  places shared by several regions, re-looked up by name: "
            f"{', '.join(f'{rid} -> {places[rid]}' for rid in changed)}")
    return changed


SPECIES_COUNTS_LIMIT = 10000   # the API serves at most 20 pages of 500
_children: dict[int, list[int]] = {}


def fetch_place_species_counts(place_id: int, cache_dir: Path, taxon_id: int = 1) -> dict[int, int]:
    """Observation count per species below `taxon_id` (1 = Animalia) in an iNaturalist
    place (verifiable observations). The API serves at most 10,000 species per query; a
    place with more (US, Australia, Brazil … for plants, two dozen countries for animals) is
    fetched per child taxon, recursively, so rare species there are not lost. Cached per place
    and taxon (a cached list of exactly 10,000 is from before the split and is fetched again)."""
    folder = "inat_species_counts" if taxon_id == 1 else f"inat_species_counts_{taxon_id}"
    path = cache_dir / folder / f"{place_id}.json"
    if path.exists():
        cached = json.loads(path.read_text())
        if len(cached) != SPECIES_COUNTS_LIMIT:
            return {int(k): v for k, v in cached.items()}
    counts = _species_counts(place_id, taxon_id)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(counts))
    return counts


def _species_counts(place_id: int, taxon_id: int) -> dict[int, int]:
    query = f"observations/species_counts?place_id={place_id}&taxon_id={taxon_id}&verifiable=true&per_page=500"
    data = inat_get(f"{query}&page=1")
    if data["total_results"] > SPECIES_COUNTS_LIMIT:
        if taxon_id not in _children:
            kids = inat_get(f"taxa?parent_id={taxon_id}&is_active=true&per_page=500")["results"]
            _children[taxon_id] = [k["id"] for k in kids]
        log(f"    place {place_id}: {data['total_results']:,} species below taxon {taxon_id}, "
            f"fetched per {len(_children[taxon_id])} child taxa")
        counts: dict[int, int] = {}
        for child in _children[taxon_id]:
            counts.update(_species_counts(place_id, child))
        return counts
    counts = {row["taxon"]["id"]: row["count"] for row in data["results"]}
    for page in range(2, -(-data["total_results"] // 500) + 1):
        for row in inat_get(f"{query}&page={page}")["results"]:
            counts[row["taxon"]["id"]] = row["count"]
    return counts


def fetch_regional_observations(regions, cache_dir: Path, taxa: list[int]) -> dict[str, dict[int, int]]:
    """{country region id: {taxon id: observations in that country}}."""
    places = fetch_country_places(regions, cache_dir)
    result = {}
    todo = [r for r in regions if r["id"] in places]
    log(f"Fetching observation counts for {len(todo)} countries (cached per country)")
    for i, r in enumerate(todo, 1):
        counts: dict[int, int] = {}
        for taxon_id in taxa:
            counts.update(fetch_place_species_counts(places[r["id"]], cache_dir, taxon_id))
        result[r["id"]] = counts
        if i % 25 == 0:
            log(f"  {i}/{len(todo)} countries")
    return result


def apply_preferred_names(vernacular, taxon_ids: set[int], languages: set[str], cache_dir: Path) -> dict[int, int]:
    """Returns worldwide observation counts (from the 'en' pass)."""
    """Move iNaturalist's preferred name to the front of each name list. A preferred
    name is only used if the archive lists it for that language (the API may fall
    back to another language)."""
    counts: dict[int, int] = {}
    for language in sorted(languages):
        info = fetch_taxon_info(taxon_ids, language, cache_dir, need_counts=language == "en")
        if language == "en":
            counts = {tid: info[tid][1] or 0 for tid in taxon_ids if tid in info}
        changed = 0
        for tid in taxon_ids:
            names = vernacular.get((tid, language))
            name = info.get(tid, (None, None))[0]
            if not names or not name:
                continue
            match = next((n for n in names if n.casefold() == name.casefold()), None)
            if match and names[0] != match:
                names.remove(match)
                names.insert(0, match)
                changed += 1
        log(f"  '{language}': preferred name differs from the archive's first name for {changed} taxa")
    return counts


# --------------------------------------------------------------------------- range x region

_COUNTRIES = None  # (geoms, tree) shared with workers via fork
WORLD = shapely.box(-180, -90, 180, 90)
KM2_PER_DEG2 = 12364.0  # at the equator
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


def encode_range(geom, keep_islands: bool = False,
                 max_tolerance: float = 0.4) -> tuple[tuple[float, float, float, float], bytes] | None:
    """Simplify a range for display and encode it compactly.

    Tolerance scales with the range size: continental ranges are simplified to
    ~0.4° (max_tolerance), small ranges keep ~0.02-0.05° detail. With keep_islands
    (ranges clipped to land, clip_ranges.py) every piece is simplified by at most a tenth
    of its own size and small pieces are kept: a small island is then still in a
    continental range.
    Encoding (raw DEFLATE):
      varint polygonCount, then per polygon: varint ringCount, then per ring
      (exterior first): varint pointCount, then zigzag-varint deltas of
      (lon, lat) in RANGE_QUANTUM units. Deltas continue across rings."""
    tolerance = min(max_tolerance, max(RANGE_QUANTUM, np.sqrt(shapely.area(geom)) / 30))
    if keep_islands:
        parts = [p for p in shapely.get_parts(shapely.get_parts(geom)) if p.geom_type == "Polygon"]
        simple = shapely.make_valid(shapely.union_all(
            [shapely.simplify(p, min(tolerance, max(RANGE_QUANTUM, np.sqrt(p.area) / 10)), preserve_topology=True)
             for p in parts]))
        tolerance = RANGE_QUANTUM  # for the sliver filter below
    else:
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


def _closure_pole(ring) -> str | None:
    """'S' or 'N' if the ring wraps around the globe (it jumps across ±180°) and was
    closed through that pole, otherwise None."""
    c = np.asarray(ring.coords)
    if np.abs(np.diff(c[:, 0])).max(initial=0) <= 180:
        return None
    if (c[:, 1] <= -89.999).any():
        return "S"
    if (c[:, 1] >= 89.999).any():
        return "N"
    return None


def repair_polar(geom):
    """Repair ranges that wrap around the globe.

    About 0.3 % of the range maps (e.g. a Southern Ocean band for seals, or the
    near-global range of the house cat) contain pieces whose boundary line runs
    all the way around the globe. They are stored cut at the antimeridian and
    closed through a pole, which in a flat lon/lat plane overlaps the other
    pieces and makes the range cover nearly the whole world. A piece closed
    through the South Pole means "the zone just south of this line is in the
    range", one closed through the North Pole means "the zone just north of it".
    Rebuild the range from the zones between those lines plus all other pieces."""
    parts = [p for p in shapely.get_parts(geom) if p.geom_type == "Polygon"]
    wrapping, normal = [], []
    for p in parts:
        pole = _closure_pole(p.exterior)
        if pole:
            wrapping.append((p, pole))
        else:
            normal.append(p)
    if not wrapping:
        return geom

    # The region south of each line, ordered from the southern-most line north.
    south = [shapely.make_valid(shapely.Polygon(p.exterior)) if pole == "S"
             else shapely.difference(WORLD, shapely.make_valid(shapely.Polygon(p.exterior)))
             for p, pole in wrapping]
    order = np.argsort([s.area for s in south])
    zones, previous = [], None
    for s in [south[i] for i in order] + [WORLD]:
        zones.append(s if previous is None else shapely.difference(s, previous))
        previous = s
    inside = [False] * len(zones)
    for rank, i in enumerate(order):
        inside[rank if wrapping[i][1] == "S" else rank + 1] = True

    pieces = [z for z, keep in zip(zones, inside) if keep and not z.is_empty]
    result = shapely.union_all(pieces + [shapely.make_valid(p) for p in normal])
    holes = [shapely.make_valid(shapely.Polygon(h)) for p, _ in wrapping for h in p.interiors]
    if holes:
        result = shapely.difference(result, shapely.union_all(holes))
    return shapely.make_valid(result)


def km2(geoms) -> np.ndarray:
    """Approximate area in km² of lon/lat geometries (each part scaled by the cosine
    of its own latitude, so large countries like Russia stay reasonably accurate)."""
    geoms = np.asarray(geoms, dtype=object)
    parts, index = shapely.get_parts(geoms, return_index=True)
    keep = ~shapely.is_empty(parts)
    parts, index = parts[keep], index[keep]
    if len(parts) == 0:
        return np.zeros(len(geoms))
    part_km2 = shapely.area(parts) * KM2_PER_DEG2 * np.cos(np.radians(shapely.get_y(shapely.centroid(parts))))
    return np.bincount(index, weights=part_km2, minlength=len(geoms))


def _overlap_chunk(args):
    wkb, taxon_ids = args
    geoms, tree, country_km2 = _COUNTRIES
    g = np.array([shapely.make_valid(repair_polar(x)) for x in shapely.from_wkb(wkb)], dtype=object)
    shapely.prepare(g)
    ri, ci = tree.query(g, predicate="intersects")
    # Overlap of each range with each country it touches, in km².
    overlap = np.empty(len(ri))
    covers = shapely.contains(g[ri], geoms[ci])  # range covers the whole country
    overlap[covers] = country_km2[ci[covers]]
    rest = ~covers
    if rest.any():
        overlap[rest] = km2(shapely.intersection(g[ri[rest]], geoms[ci[rest]]))
    overlaps = [(int(taxon_ids[r]), int(c), float(a)) for r, c, a in zip(ri, ci, overlap)]
    range_km2 = {int(t): float(a) for t, a in zip(taxon_ids, km2(g))}
    shapes = {}
    for i, geom in enumerate(g):
        encoded = encode_range(geom)
        if encoded:
            shapes[int(taxon_ids[i])] = encoded
    return overlaps, range_km2, shapes


def select_presence(overlaps, range_km2, country_km2, args):
    """Decide in which countries a taxon lives. Range maps are built from ~1,770 km²
    H3 cells, so ranges spill a few cells across borders. A country counts when the
    range covers at least --min-country-share of it, or at least --min-area-km2 of it
    (large countries), or the country holds at least --min-range-share of the
    range's land area (species with small ranges). Mostly-marine ranges (less than
    --marine-land-share on land) only touch coastlines, so they count in every
    country they touch."""
    land = defaultdict(float)
    for tid, _, area in overlaps:
        land[tid] += area
    marine = {tid for tid, total in range_km2.items() if total > 0 and land[tid] < args.marine_land_share * total}
    kept, spill = [], 0
    for tid, ci, area in overlaps:
        if (tid in marine
                or area >= args.min_country_share * country_km2[ci]
                or area >= args.min_area_km2
                or (land[tid] > 0 and area >= args.min_range_share * land[tid])):
            kept.append((tid, ci))
        else:
            spill += 1
    log(f"Kept {len(kept)} taxon/country pairs, dropped {spill} border spill-overs "
        f"({len(marine)} mostly-marine ranges kept on every coast they touch)")
    return kept, land


def intersect_ranges(gpkg: Path, pool, args, group: str):
    """Return range metadata, (taxon_id, country_index) pairs for every country
    a range intersects, and the encoded display shape of every range."""
    df = pyogrio.read_dataframe(gpkg)
    wrapping = [name for name, g in zip(df.name, df.geometry.values)
                if any(_closure_pole(p.exterior) for p in shapely.get_parts(g) if p.geom_type == "Polygon")]
    if wrapping:
        log(f"  repairing {len(wrapping)} globe-wrapping ranges: {', '.join(wrapping[:12])}"
            + (" ..." if len(wrapping) > 12 else ""))
    meta = {int(r.taxon_id): {"range_name": r.name, "range_rank": r.rank,
                              "iconic": r.iconic_taxon_name, "group": group}
            for r in df[["taxon_id", "name", "rank", "iconic_taxon_name"]].itertuples(index=False)}
    wkb = shapely.to_wkb(df.geometry.values)
    ids = df["taxon_id"].to_numpy()
    chunk = 100
    jobs = [(wkb[i:i + chunk], ids[i:i + chunk]) for i in range(0, len(ids), chunk)]
    overlaps, range_km2, shapes = [], {}, {}
    for o_, k_, s_ in pool.imap_unordered(_overlap_chunk, jobs):
        overlaps.extend(o_)
        range_km2.update(k_)
        shapes.update(s_)
    return meta, overlaps, range_km2, shapes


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


# --------------------------------------------------------------------------- domestic animals

def load_domestic(path: Path) -> tuple[set[str], dict[str, set[str]]]:
    """Reads domestic_animals.tsv: names to remove, and names limited to native regions."""
    removed, native = set(), {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.split("#", 1)[0].rstrip()
        if not line.strip():
            continue
        name, _, regions_field = line.partition("\t")
        allowed = {r.strip() for r in regions_field.split(",") if r.strip()}
        if allowed:
            native[name.strip()] = allowed
        else:
            removed.add(name.strip())
    return removed, native


def apply_domestic(taxa: dict, pairs: list, regions: list, path: Path):
    """Set domestic taxa aside (domestic_taxa.py adds them back at the end, by where they
    are observed) and limit pet/farm-inflated taxa to their native regions."""
    removed, native = load_domestic(path)
    by_name = {t["scientific_name"]: tid for tid, t in taxa.items()}
    dropped = [name for name in sorted(removed) if name in by_name]
    for name in dropped:
        del taxa[by_name[name]]
    log(f"Set aside {len(dropped)} domestic taxa: {', '.join(dropped)}")
    limits = {by_name[name]: allowed for name, allowed in native.items() if name in by_name}

    def region_ids(r):
        return {r["id"], f"subregion:{slug(r['subregion'])}", f"continent:{slug(r['continent'])}"}

    country_ids = [region_ids(r) for r in regions]
    before = len(pairs)
    pairs = [(tid, ci) for tid, ci in pairs if tid not in limits or country_ids[ci] & limits[tid]]
    log(f"Limited {len(limits)} taxa to their native range ({before - len(pairs)} country entries removed)")
    return taxa, pairs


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
    region_count INTEGER NOT NULL DEFAULT 0,
    observation_count INTEGER NOT NULL DEFAULT 0,   -- iNaturalist observations worldwide
    -- Smallest regions holding >= --endemic-share of the range's land area (or NULL)
    endemic_country TEXT, endemic_subregion TEXT, endemic_continent TEXT
);
CREATE TABLE higher_taxon (
    id INTEGER PRIMARY KEY,         -- iNaturalist taxon id of a class, order or family
    rank TEXT NOT NULL,
    scientific_name TEXT NOT NULL,
    common_name TEXT,               -- preferred English name
    UNIQUE (rank, scientific_name)
);
CREATE TABLE vernacular_name (        -- non-English names for taxon and higher_taxon ids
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
    observation_count INTEGER NOT NULL DEFAULT 0,  -- iNaturalist observations in the region
    PRIMARY KEY (region_key, taxon_id)
) WITHOUT ROWID;
"""


def endemic_regions(regions, countries: set[int], land: dict[int, float], share: float):
    """(country, subregion, continent) ids where the taxon is endemic, else None per
    level: all countries it lives in lie in that region, or the region holds at
    least `share` of the range's land area (ignores spill onto small neighbours)."""
    total = sum(land.values())
    result = []
    for key in ("id", "subregion_id", "continent_id"):
        ids = {regions[ci][key] for ci in countries}
        if len(ids) == 1:
            result.append(ids.pop())
            continue
        by_region: dict[str, float] = defaultdict(float)
        for ci, area in land.items():
            by_region[regions[ci][key]] += area
        best, best_area = max(by_region.items(), key=lambda kv: kv[1], default=(None, 0))
        result.append(best if total > 0 and best_area / total >= share else None)
    return tuple(result)


def write_database(out: Path, regions, taxa, higher, vernacular, pairs, land_overlap, endemic_share,
                   observations, regional_observations, languages, info):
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
        r["subregion_id"], r["continent_id"] = sub_id, cont_id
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
    countries_of: dict[int, set[int]] = defaultdict(set)
    for tid, ci in pairs:
        countries_of[tid].add(ci)
    rows = []
    for tid in sorted(used):
        t = taxa[tid]
        en = vernacular.get((tid, "en"))
        endemic = endemic_regions(regions, countries_of[tid], land_overlap.get(tid, {}), endemic_share)
        rows.append((tid, t["scientific_name"], en[0] if en else None, t["rank"], t["group"],
                     t["phylum"], t["class"], t["order"], t["family"], t["genus"], region_count[tid],
                     observations.get(tid, 0), *endemic))
    db.executemany("INSERT INTO taxon VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", rows)
    # Classes, orders and families that occur among the used taxa.
    higher_rows = {}
    for tid in used:
        for rank in HIGHER_RANKS:
            name = taxa[tid][rank]
            hid = higher.get((rank, name)) if name else None
            if hid and hid not in higher_rows:
                en = vernacular.get((hid, "en"))
                higher_rows[hid] = (hid, rank, name, en[0] if en else None)
    db.executemany("INSERT INTO higher_taxon VALUES (?,?,?,?)", sorted(higher_rows.values()))
    named = used | set(higher_rows)
    db.executemany(
        "INSERT INTO vernacular_name VALUES (?,?,?)",
        [(tid, lang, names[0]) for (tid, lang), names in vernacular.items() if tid in named and lang != "en"],
    )
    # Observations per region: countries from iNaturalist, aggregates summed.
    region_obs: dict[str, dict[int, int]] = defaultdict(lambda: defaultdict(int))
    for r in regions:
        counts = regional_observations.get(r["id"], {})
        for tid in by_region.get(r["id"], ()):
            n = counts.get(tid, 0)
            if n:
                for rid in (r["id"], r["subregion_id"], r["continent_id"]):
                    region_obs[rid][tid] += n
    db.executemany(
        "INSERT INTO region_taxon VALUES (?,?,?)",
        ((region_key[rid], tid, region_obs[rid].get(tid, 0) if rid in region_obs else 0)
         for rid, tids in sorted(by_region.items()) for tid in sorted(tids)),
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
    p.add_argument("--kingdom", choices=sorted(KINGDOMS), default="animals",
                   help="Which catalog to build: animals (AnimalGuide.sqlite) or plants "
                        "(plants and fungi, PlantGuide.sqlite)")
    p.add_argument("--output", type=Path, help="Catalog file (default: Resources/<kingdom's file>)")
    p.add_argument("--groups", help="Comma separated range collections (default: all of the kingdom's)")
    p.add_argument("--languages", default=DEFAULT_LANGUAGES, help="Vernacular name languages to keep")
    p.add_argument("--domestic", type=Path,
                   help="Domestic taxa to remove / limit to their native range (animals: domestic_animals.tsv)")
    p.add_argument("--min-country-share", type=float, default=0.02,
                   help="A taxon lives in a country if its range covers at least this share of it ...")
    p.add_argument("--min-area-km2", type=float, default=25000,
                   help="... or at least this many km² of it (large countries) ...")
    p.add_argument("--min-range-share", type=float, default=0.25,
                   help="... or the country holds at least this share of the range's land area")
    p.add_argument("--marine-land-share", type=float, default=0.25,
                   help="Ranges with less than this share on land count in every country they touch")
    p.add_argument("--endemic-share", type=float, default=0.95,
                   help="A region holding this share of a range's land area makes the taxon endemic to it")
    p.add_argument("--preferred-name-languages", default="en,de",
                   help="Languages for which preferred names are fetched from the API (others use archive order)")
    p.add_argument("--skip-preferred-names", action="store_true",
                   help="Don't query the iNaturalist API for preferred common names (uses archive order)")
    p.add_argument("--skip-observations", action="store_true",
                   help="Don't fetch per-country observation counts from the iNaturalist API")
    p.add_argument("--min-observations", type=int, default=3,
                   help="Verifiable iNaturalist observations in a country that make a taxon count there")
    p.add_argument("--ranks", default="species",
                   help="Taxon ranks to keep (comma separated, empty = all). Range maps also exist for genera etc.")
    p.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="Worker processes")
    p.add_argument("--ranges-output", type=Path, help="Range file (default: Resources/<kingdom's file>)")
    p.add_argument("--simplify", type=float, default=0.01, help="Country polygon simplification (degrees)")
    args = p.parse_args()

    kingdom = KINGDOMS[args.kingdom]
    resources = here.parent / "AnimalGuide" / "Resources"
    args.output = args.output or resources / kingdom["output"]
    args.ranges_output = args.ranges_output or resources / kingdom["ranges"]
    if args.domestic is None and kingdom["domestic"]:
        args.domestic = here / kingdom["domestic"]
    groups = [g.strip() for g in (args.groups or ",".join(kingdom["groups"])).split(",") if g.strip()]
    languages = {l.strip().lower() for l in args.languages.split(",")} | {"en"}
    cache = args.cache_dir

    metadata = json.loads(download(f"{RANGE_BASE}/metadata.json", cache / "metadata.json").read_text())
    dwca = download(TAXONOMY_URL, cache / "inaturalist-taxonomy.dwca.zip")
    countries_zip = download(COUNTRIES_URL, cache / "ne_10m_admin_0_countries.zip")

    global _COUNTRIES
    regions, country_geoms = load_countries(countries_zip, args.simplify)
    shapely.prepare(country_geoms)
    country_km2 = km2(country_geoms)
    _COUNTRIES = (country_geoms, shapely.STRtree(country_geoms), country_km2)
    log(f"Loaded {len(regions)} countries")
    pool = multiprocessing.get_context("fork").Pool(args.jobs)

    range_meta: dict[int, dict] = {}
    pairs: list[tuple[int, int]] = []
    shapes: dict[int, tuple] = {}
    overlaps: list[tuple[int, int, float]] = []
    range_km2: dict[int, float] = {}
    for name in range_archive_names(metadata, groups):
        gpkg = download(f"{RANGE_BASE}/{name}", cache / "ranges" / name)
        group = re.match(r"iNaturalist_geomodel_(.+?)(?:_\d+)?\.gpkg", name).group(1)
        log(f"Intersecting {name}")
        meta, o_, k_, s_ = intersect_ranges(gpkg, pool, args, group)
        range_km2.update(k_)
        overlaps.extend(o_)
        p_ = o_
        range_meta.update(meta)
        shapes.update(s_)
        log(f"  {len(meta)} ranges touch {len(p_)} taxon/country pairs")

    pool.close()
    pairs, _ = select_presence(overlaps, range_km2, country_km2, args)
    land_overlap = defaultdict(dict)  # taxon -> {country: km²}, for endemism
    for tid, ci, area in overlaps:
        land_overlap[tid][ci] = area
    ranks = {r.strip() for r in args.ranks.split(",") if r.strip()}
    # Species observed in a country on iNaturalist count there too, so species
    # without a range map (too few observations for the geomodel) are included,
    # and real edge populations dropped by the spill-over rule come back.
    regional_observations = {} if args.skip_observations else fetch_regional_observations(
        regions, cache, kingdom["observation_taxa"])
    country_index = {r["id"]: ci for ci, r in enumerate(regions)}
    observed_pairs = {(tid, country_index[rid])
                      for rid, counts in regional_observations.items()
                      for tid, n in counts.items() if n >= args.min_observations}
    new = observed_pairs - set(pairs)
    log(f"Observed on iNaturalist (>= {args.min_observations} verifiable observations): "
        f"{len(new)} extra taxon/country pairs, {len({t for t, _ in new} - set(range_meta))} taxa without a range map")
    pairs = sorted(set(pairs) | observed_pairs)
    all_taxa, higher = load_taxa(dwca, set(range_meta) | {tid for tid, _ in observed_pairs}, kingdom["kingdoms"])
    taxa = {tid: t for tid, t in all_taxa.items() if not ranks or t["rank"] in ranks}
    if args.domestic:
        taxa, pairs = apply_domestic(taxa, pairs, regions, args.domestic)
    if args.kingdom == "plants":
        for t in taxa.values():
            t["group"] = plant_group_for(t)
        algae = [tid for tid, t in taxa.items() if t["group"] is None]
        for tid in algae:
            del taxa[tid]
        log(f"Dropped {len(algae)} algae (no plant group)")
    else:
        for tid, t in taxa.items():
            t["group"] = range_meta[tid]["group"] if tid in range_meta else group_for(t)
    log(f"Kept {len(taxa)} taxa (ranks: {', '.join(sorted(ranks)) or 'all'})")
    log("Reading vernacular names")
    vernacular = load_vernacular(dwca, set(taxa) | set(higher.values()), languages)
    if not args.skip_preferred_names:
        named = {tid for tid, _ in pairs if tid in taxa}
        named |= {higher[(rank, taxa[tid][rank])] for tid in named for rank in HIGHER_RANKS
                  if taxa[tid][rank] and (rank, taxa[tid][rank]) in higher}
        api_languages = {l.strip() for l in args.preferred_name_languages.split(",") if l.strip()}
        observations = apply_preferred_names(vernacular, named, (languages & api_languages) | {"en"}, cache)
    else:
        observations = {}

    info = {"geomodel_version": str(metadata.get("version")),
            "built_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "groups": ",".join(groups), "kingdom": args.kingdom}
    n_taxa, n_regions = write_database(args.output, regions, taxa, higher, vernacular, pairs,
                                       land_overlap, args.endemic_share, observations,
                                       regional_observations, languages, info)
    move_out(args.output, companion_path(args.output, kingdom["names"]), NAMES_TABLES)
    log(f"Wrote {args.output} ({args.output.stat().st_size / 1e6:.1f} MB): {n_taxa} taxa, {n_regions} regions; "
        f"names in {kingdom['names']}")
    write_ranges(args.ranges_output, shapes, {tid for tid, _ in pairs if tid in taxa}, info)
    log(f"Wrote {args.ranges_output} ({args.ranges_output.stat().st_size / 1e6:.1f} MB)")
    if args.domestic:
        from domestic_taxa import add_domestic_taxa
        add_domestic_taxa(args.output, args.domestic, cache, args.min_observations)


if __name__ == "__main__":
    main()
