#!/usr/bin/env python3
"""Keep land animals' range maps on land and sea animals' maps at sea.

iNaturalist's range maps are built from H3 cells (about 1,770 km² each) and spread
over water the model cannot rule out: the ranges of widespread land animals (house mouse,
brown rat, house fly, honey bee, house gecko …) are mostly open ocean between the
islands they were brought to, and a reef animal's map reaches over the shore. Everything
that reads the shapes inherits that: the biome shares, "lives here" for a pinned place,
photo identification's location prior and the drawn map.

This step sorts each mapped taxon into a realm, from its traits and taxonomy:

- `land`: land and freshwater animals (insects, arachnids, amphibians, land mammals and
  reptiles, land birds without sea or coast habitat, land snails, woodlice, freshwater fish,
  mussels and crayfish …). Their shape is clipped to land plus a coastal band
  (`COAST_DEG`, about 20 km), without Antarctica, and the sea is dropped from their biomes.
  Freshwater lies on land, so freshwater animals belong here.
- `sea`: animals that only live in the sea (whales, dolphins, seals, marine fish, sea
  turtles and sea snakes, corals, sea stars, octopuses, marine snails and crabs …). Their
  shape loses the land more than `COAST_DEG` from the shore and their biomes keep only sea
  and mangroves. A taxonomy-only guess also needs the measured range to be mostly sea,
  so a freshwater sponge or a land crab in a "marine" order stays as it was.
- `both`: coastal and amphibious animals (seabirds, gulls, water birds, otters, polar bear,
  crocodiles, marine iguana, salmon and eels, land and ghost crabs …) and anything the data
  cannot place. Shape and biomes stay as they are (sea counts once it is half the range).

Land is the Natural Earth admin-0 countries file `build_database.py` already downloads
(public domain), unioned, simplified and buffered, cut into tiles so each range only
meets the coastline near it. A clip that would leave less than `MIN_KEEP` of a range
keeps the original (an island too small for the land file). Shapes are re-encoded with
`build_database.encode_range`, so the format the app reads is unchanged.

It runs in `build_traits.py` after the aquatic biomes, and can be applied to an existing
catalog (needs `.cache/traits/biome_raster_0.1.npy` or the ecoregions download):

  python3 DataPipeline/land_sea.py AnimalGuide/Resources/AnimalGuide.sqlite
"""

from __future__ import annotations

import argparse
import math
import multiprocessing
import os
import pickle
import sqlite3
import sys
import time
import zlib
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"

BIOMES = {
    1: "tropical_forest", 2: "dry_forest", 3: "dry_forest", 4: "temperate_forest", 5: "conifer_forest",
    6: "taiga", 7: "savanna", 8: "temperate_grassland", 9: "flooded_grassland", 10: "montane_grassland",
    11: "tundra", 12: "mediterranean", 13: "desert", 14: "mangroves",
}
GRID = 0.1  # degrees per biome raster cell (~11 km)
MIN_SHARE = 3  # % of a range a biome needs to be listed
SEA_BIOMES = ("sea", "mangroves")

COAST_DEG = 0.2   # coastal band kept on either side of the shore (~22 km)
LAND_SIMPLIFY = 0.02
TILE_DEG = 10
MIN_KEEP = 0.02   # keep the original shape when a clip would leave less than this share

# --- realms ---------------------------------------------------------------------------

LAND_CLASSES = {"Insecta", "Arachnida", "Amphibia", "Diplopoda", "Chilopoda", "Entognatha", "Collembola",
                "Symphyla", "Pauropoda", "Clitellata", "Eurotatoria", "Phylactolaemata", "Branchiopoda"}
LAND_PHYLA = {"Onychophora", "Tardigrada"}
LAND_ORDERS = {"Stylommatophora", "Architaenioglossa", "Unionida", "Sphaeriida", "Tricladida"}
LAND_FAMILIES = {
    # woodlice (Oniscidea)
    "Armadillidiidae", "Porcellionidae", "Oniscidae", "Trachelipodidae", "Philosciidae", "Armadillidae",
    "Agnaridae", "Cylisticidae", "Platyarthridae", "Trichoniscidae", "Styloniscidae", "Scleropactidae",
    "Eubelidae", "Detonidae",
    # freshwater isopods, crayfish, freshwater crabs and shrimps, freshwater bivalves
    "Asellidae", "Astacidae", "Cambaridae", "Parastacidae", "Cambaroididae", "Potamidae", "Potamonautidae",
    "Pseudothelphusidae", "Trichodactylidae", "Gecarcinucidae", "Atyidae", "Cyrenidae", "Dreissenidae",
    # land slugs outside Stylommatophora
    "Veronicellidae",
    # freshwater and land turtles
    "Testudinidae", "Emydidae", "Geoemydidae", "Chelidae", "Kinosternidae", "Trionychidae", "Pelomedusidae",
    "Podocnemididae", "Chelydridae", "Platysternidae", "Dermatemydidae", "Carettochelyidae",
}
# Marine by taxonomy; used only when the measured range is mostly sea.
SEA_CLASSES = {
    "Cephalopoda", "Polyplacophora", "Scaphopoda", "Solenogastres", "Caudofoveata", "Monoplacophora",
    "Anthozoa", "Scyphozoa", "Cubozoa", "Hydrozoa", "Staurozoa", "Asteroidea", "Echinoidea", "Ophiuroidea",
    "Holothuroidea", "Crinoidea", "Ascidiacea", "Thaliacea", "Appendicularia", "Polychaeta", "Hexanauplia",
    "Thecostraca", "Gymnolaemata", "Stenolaemata", "Tentaculata", "Nuda", "Demospongiae", "Calcarea",
    "Hexactinellida", "Homoscleromorpha", "Merostomata", "Pycnogonida", "Pilidiophora", "Palaeonemertea",
    "Rhynchonellata", "Lingulata", "Craniata", "Leptocardii", "Sipunculidea", "Phascolosomatidea",
}
SEA_PHYLA = {"Phoronida", "Echinodermata", "Ctenophora", "Brachiopoda", "Chaetognatha", "Hemichordata"}
SEA_ORDERS = {
    "Nudibranchia", "Neogastropoda", "Littorinimorpha", "Trochida", "Cephalaspidea", "Lepetellida",
    "Nacellida", "Aplysiida", "Pleurobranchida", "Patellida", "Siphonariida", "Seguenziida", "Umbraculida",
    "Pteropoda", "Runcinida", "Sacoglossa",
    "Venerida", "Cardiida", "Arcida", "Pectinida", "Ostreida", "Mytilida", "Myida", "Carditida", "Lucinida",
    "Adapedonta", "Limida", "Solemyida", "Gastrochaenida", "Galeommatida", "Nuculida", "Nuculanida",
    "Pholadomyida", "Anomalodesmata",
    "Decapoda", "Isopoda", "Stomatopoda", "Euphausiacea", "Mysida", "Polycladida", "Sipuncula",
}
SEA_FAMILIES = {"Cheloniidae", "Dermochelyidae"}  # sea turtles
SEA_GENERA = {"Hydrophis", "Aipysurus", "Emydocephalus", "Microcephalophis", "Hydrelaps", "Ephalophis",
              "Parahydrophis"}  # sea snakes (not the sea kraits, which come ashore)
# Coastal and amphibious: stay as they are.
BOTH_FAMILIES = {"Gecarcinidae", "Coenobitidae", "Ocypodidae", "Sesarmidae", "Varunidae", "Palaemonidae",
                 "Grapsidae", "Ligiidae", "Tylidae", "Talitridae", "Ellobiidae", "Onchidiidae"}
BOTH_TAXA = {"Ursus maritimus", "Vulpes lagopus", "Lontra felina", "Amblyrhynchus cristatus"}
MARINE_MAMMAL_FAMILIES = {
    "Balaenidae", "Balaenopteridae", "Eschrichtiidae", "Neobalaenidae", "Cetotheriidae", "Delphinidae",
    "Phocoenidae", "Monodontidae", "Physeteridae", "Kogiidae", "Ziphiidae", "Pontoporiidae", "Phocidae",
    "Otariidae", "Odobenidae", "Dugongidae", "Trichechidae",
}  # river dolphins and lake seals are not mostly at sea, so they stay as they are
SEABIRD_FAMILIES = {
    "Procellariidae", "Hydrobatidae", "Oceanitidae", "Diomedeidae", "Spheniscidae", "Alcidae", "Laridae",
    "Stercorariidae", "Sulidae", "Fregatidae", "Phaethontidae", "Phalacrocoracidae", "Pelecanidae",
    "Gaviidae", "Pelecanoididae", "Haematopodidae", "Rynchopidae",
}
FISH_CLASSES = {"Actinopterygii", "Chondrichthyes", "Elasmobranchii", "Holocephali", "Myxini",
                "Petromyzonti", "Sarcopterygii"}
# A coastal land animal ("coast" habitat without water or sea) fits the coastal band.
# Water birds, turtles, crocodiles, frogs and aquatic insects nest, bask or fly over land.
LEAVES_WATER = {"Aves", "Reptilia", "Amphibia", "Insecta", "Arachnida"}
MARINE_HABITATS = {"sea", "reef"}
SHORE_HABITATS = {"sea", "reef", "coast"}


def _set(text: str | None) -> set[str]:
    return set(filter(None, (text or "").split(",")))


def _shares(text: str | None) -> dict[str, int]:
    out = {}
    for part in filter(None, (text or "").split(",")):
        name, _, value = part.partition(":")
        out[name] = int(value or 0)
    return out


def fully_aquatic(group: str | None, class_name: str | None, lifestyle: str | None) -> bool:
    """As aquatic_biomes.is_fully_aquatic: never leaves the water."""
    if group in LEAVES_WATER:
        return False
    if lifestyle:
        return lifestyle == "water"
    return group == "Actinopterygii" or class_name in FISH_CLASSES


def realm(row: dict) -> str:
    """`land`, `sea` or `both` for one taxon (see the module docstring).

    `row` has scientific_name, iconic_group, phylum, class, order, family, genus,
    habitats, lifestyle and biomes (as stored in AnimalGuide.sqlite)."""
    group, cls, order, family = row["iconic_group"], row["class"], row["order"], row["family"]
    habitats, lifestyle = _set(row["habitats"]), _set(row["lifestyle"])
    shares = _shares(row["biomes"])
    # Measured mostly at sea (build_traits keeps the sea share only from 50 %), or
    # already turned into water biomes by aquatic_biomes.
    mostly_sea = shares.get("sea", 0) >= 50
    if row["scientific_name"] in BOTH_TAXA or family in BOTH_FAMILIES:
        return "both"
    if fully_aquatic(group, cls, row["lifestyle"]):
        fresh, marine = "freshwater" in habitats, bool(habitats & MARINE_HABITATS)
        if fresh and not marine:
            return "land"
        if marine and not fresh:
            return "sea"
        if not fresh and not marine and mostly_sea:
            return "sea"   # whales, seals (coast, rock) …
        return "both"      # salmon, eels, bull sharks; no data
    if family in SEA_FAMILIES or row["genus"] in SEA_GENERA or family in MARINE_MAMMAL_FAMILIES:
        return "sea" if mostly_sea else "both"
    if group == "Aves":
        if habitats & MARINE_HABITATS or "water" in lifestyle or family in SEABIRD_FAMILIES:
            return "both"
        return "land"
    if group == "Mammalia":
        if habitats & MARINE_HABITATS or "water" in lifestyle:
            return "both"
        return "land"
    if group == "Reptilia":
        if habitats & MARINE_HABITATS or (habitats & {"coast"} and "water" in lifestyle):
            return "both"
        if "water" in lifestyle and not habitats and family not in LAND_FAMILIES:
            return "both"   # crocodiles, water snakes … without habitat data
        return "land"
    if habitats & MARINE_HABITATS:
        return "sea" if mostly_sea and not habitats - SHORE_HABITATS else "both"
    if cls in LAND_CLASSES or row["phylum"] in LAND_PHYLA or order in LAND_ORDERS or family in LAND_FAMILIES:
        return "land"
    if cls in SEA_CLASSES or row["phylum"] in SEA_PHYLA or order in SEA_ORDERS:
        return "sea" if mostly_sea else "both"
    return "both"


def realms(connection: sqlite3.Connection) -> dict[int, str]:
    columns = ("scientific_name", "iconic_group", "phylum", "class", "order", "family", "genus",
               "habitats", "lifestyle", "biomes")
    rows = connection.execute(
        'SELECT t.id, t.scientific_name, t.iconic_group, t.phylum, t.class, t."order", t.family, t.genus, '
        "tt.habitats, tt.lifestyle, tt.biomes FROM taxon t LEFT JOIN taxon_trait tt ON tt.taxon_id = t.id")
    return {r[0]: realm(dict(zip(columns, r[1:]))) for r in rows}


# --- shapes ---------------------------------------------------------------------------

def _varints(data: bytes):
    """Zigzag varints (build_database._varint zigzags every value, counts included)."""
    value = shift = 0
    for byte in data:
        value |= (byte & 0x7F) << shift
        if byte & 0x80:
            shift += 7
        else:
            yield (value >> 1) ^ -(value & 1)
            value = shift = 0


def decode_range(blob: bytes, quantum: float):
    """Inverse of build_database.encode_range: list of polygons, each a list of rings."""
    raw = zlib.decompress(blob, -15)
    it = _varints(raw)
    px = py = 0
    polygons = []
    for _ in range(next(it)):
        rings = []
        for _ in range(next(it)):
            coords = []
            for _ in range(next(it)):
                px += next(it)
                py += next(it)
                coords.append((px * quantum, py * quantum))
            rings.append(coords)
        polygons.append(rings)
    return polygons


def range_geometry(blob: bytes, quantum: float):
    import shapely
    polys = [shapely.Polygon(rings[0], [r for r in rings[1:] if len(r) >= 3])
             for rings in decode_range(blob, quantum) if len(rings[0]) >= 3]
    if not polys:
        return None
    return shapely.make_valid(shapely.MultiPolygon(polys) if len(polys) > 1 else polys[0])


def land_tiles(countries_zip: Path, cache: Path = CACHE):
    """(coast, core): land grown and shrunk by COAST_DEG, each cut into TILE_DEG tiles."""
    out = cache / f"land_tiles_{COAST_DEG}_{TILE_DEG}_v2.pkl"
    if out.exists():
        with open(out, "rb") as f:
            coast_wkb, core_wkb = pickle.load(f)
    else:
        import pyogrio
        import shapely
        log("Building land tiles from Natural Earth admin-0")
        df = pyogrio.read_dataframe(f"/vsizip/{countries_zip}/ne_10m_admin_0_countries.shp", columns=["ADM0_A3"])
        geoms = shapely.simplify(shapely.make_valid(df.geometry.to_numpy()), LAND_SIMPLIFY, preserve_topology=True)
        antarctica = (df["ADM0_A3"] == "ATA").to_numpy()
        # Land animals' maps lose Antarctica: the near-global maps of the house mouse or the
        # brown rat cover all of it. Sea animals' maps lose it like any other land.
        lands = {"coast": shapely.union_all(geoms[~antarctica], grid_size=0.001)}
        lands["core"] = shapely.union_all([lands["coast"], *geoms[antarctica]], grid_size=0.001)
        coast_wkb, core_wkb = [], []
        for x in range(-180, 180, TILE_DEG):
            for y in range(-90, 90, TILE_DEG):
                pad = 2 * COAST_DEG
                window = shapely.box(x - pad, y - pad, x + TILE_DEG + pad, y + TILE_DEG + pad)
                tile = shapely.box(x, y, x + TILE_DEG, y + TILE_DEG)
                for key, grown, store in (("coast", COAST_DEG, coast_wkb), ("core", -COAST_DEG, core_wkb)):
                    piece = shapely.intersection(lands[key], window)
                    if piece.is_empty:
                        continue
                    g = shapely.intersection(shapely.buffer(piece, grown, quad_segs=2), tile)
                    g = shapely.make_valid(shapely.simplify(g, LAND_SIMPLIFY))
                    if not g.is_empty and g.area > 0:
                        store.append(shapely.to_wkb(g))
        with open(out, "wb") as f:
            pickle.dump((coast_wkb, core_wkb), f)
    import shapely
    coast = shapely.from_wkb(coast_wkb)
    core = shapely.from_wkb(core_wkb)
    shapely.prepare(coast)
    shapely.prepare(core)
    return (coast, shapely.STRtree(coast)), (core, shapely.STRtree(core))


_TILES = None


def clip(geom, kind: str):
    """Land realm: geom ∩ (land + coast band). Sea realm: geom − (land − coast band)."""
    import shapely
    (coast, coast_tree), (core, core_tree) = _TILES
    if kind == "land":
        hits = coast_tree.query(geom, predicate="intersects")
        if len(hits) == 0:
            return None
        return shapely.union_all(shapely.intersection(coast[hits], geom))
    hits = core_tree.query(geom, predicate="intersects")
    if len(hits) == 0:
        return geom
    return shapely.difference(geom, shapely.union_all(core[hits]))


def _clip_job(args):
    import shapely
    from build_database import encode_range
    tid, blob, quantum, kind = args
    geom = range_geometry(blob, quantum)
    if geom is None:
        return tid, None, "empty"
    clipped = clip(geom, kind)
    if clipped is not None:
        clipped = shapely.make_valid(clipped)
    if clipped is None or clipped.is_empty or clipped.area < MIN_KEEP * geom.area:
        return tid, None, "kept (too little left)"
    if clipped.area >= 0.995 * geom.area:
        return tid, None, "unchanged"
    polys = [p for p in shapely.get_parts(clipped) if p.geom_type in ("Polygon", "MultiPolygon")]
    if not polys:
        return tid, None, "kept (too little left)"
    encoded = encode_range(shapely.union_all(polys))
    if encoded is None:
        return tid, None, "kept (too little left)"
    return tid, encoded, "clipped"


# --- biomes ---------------------------------------------------------------------------

def measure_biomes(geom, raster: np.ndarray, kind: str | None = None) -> dict[str, int] | None:
    """Share (%) of each biome in a range, sampled on the RESOLVE raster.

    `kind` None (or `both`): the sea counts only when it is at least half the range (range
    cells along coasts reach into the sea). `land`: the sea is dropped. `sea`: only sea
    and mangroves are kept."""
    import shapely
    minx, miny, maxx, maxy = geom.bounds
    i0, i1 = max(0, int((minx + 180) / GRID)), min(raster.shape[1], int((maxx + 180) / GRID) + 1)
    j0, j1 = max(0, int((90 - maxy) / GRID)), min(raster.shape[0], int((90 - miny) / GRID) + 1)
    # Sample big ranges on a coarser lattice: shares need hundreds of cells, not millions.
    step = max(1, int(math.sqrt((i1 - i0) * (j1 - j0) / 40000)))
    ii = np.arange(i0, i1, step)
    jj = np.arange(j0, j1, step)
    xs = -180 + GRID * (ii + 0.5)
    ys = 90 - GRID * (jj + 0.5)
    gx, gy = np.meshgrid(xs, ys)
    shapely.prepare(geom)
    inside = shapely.contains_xy(geom, gx.ravel(), gy.ravel())
    if not inside.any():
        point = shapely.point_on_surface(geom)
        i = min(raster.shape[1] - 1, max(0, int((point.x + 180) / GRID)))
        j = min(raster.shape[0] - 1, max(0, int((90 - point.y) / GRID)))
        codes, weights = np.array([raster[j, i]]), np.array([1.0])
    else:
        gj, gi = np.meshgrid(jj, ii, indexing="ij")
        codes = raster[gj.ravel()[inside], gi.ravel()[inside]]
        weights = np.cos(np.radians(gy.ravel()[inside]))
    totals: dict[str, float] = defaultdict(float)
    for code, w in zip(codes.tolist(), weights.tolist()):
        totals[BIOMES.get(code, "ice" if code == 15 else "sea")] += w
    whole = sum(totals.values())
    sea = totals.get("sea", 0)
    if kind == "sea":
        kept = {k: v for k, v in totals.items() if k in SEA_BIOMES}
        totals = kept if sum(kept.values()) > 0 else {"sea": 1.0}
    elif kind == "land":
        if whole > sea:
            totals.pop("sea", None)
    elif sea < 0.5 * whole and whole > sea:
        totals.pop("sea", None)
    whole = sum(totals.values())
    shares = {k: round(100 * v / whole) for k, v in totals.items()}
    return {k: v for k, v in sorted(shares.items(), key=lambda kv: -kv[1]) if v >= MIN_SHARE} or None


_RASTER = None


def _measure_job(args):
    tid, blob, quantum, kind = args
    geom = range_geometry(blob, quantum)
    return tid, (measure_biomes(geom, _RASTER, kind) if geom is not None else None)


def apply_land_sea(connection: sqlite3.Connection, ranges: sqlite3.Connection, raster: np.ndarray,
                   countries_zip: Path, jobs: int = os.cpu_count() or 1) -> Counter:
    """Clips the range shapes in `ranges` and re-measures the biomes in `connection`.

    Fully aquatic animals keep the water biomes aquatic_biomes gave them (sea, or river and
    lake); everything else in the land or sea realm gets its biomes measured again on the
    clipped shape."""
    global _TILES, _RASTER
    counts: Counter = Counter()
    by_taxon = realms(connection)
    counts.update(f"realm {k}" for k in by_taxon.values())
    _TILES = land_tiles(countries_zip)
    _RASTER = raster
    quantum = float(dict(ranges.execute("SELECT key, value FROM meta")).get("quantum", 0.02))
    rows = [(tid, blob, quantum, by_taxon[tid]) for tid, blob in ranges.execute("SELECT taxon_id, shape FROM taxon_range")
            if by_taxon.get(tid) in ("land", "sea")]
    log(f"Clipping {len(rows)} ranges to land or sea")
    updates = []
    with multiprocessing.get_context("fork").Pool(jobs) as pool:
        for n, (tid, encoded, outcome) in enumerate(pool.imap_unordered(_clip_job, rows, chunksize=16), 1):
            counts[f"{by_taxon[tid]} {outcome}"] += 1
            if encoded:
                (minx, miny, maxx, maxy), blob = encoded
                updates.append((minx, miny, maxx, maxy, blob, tid))
            if n % 10000 == 0:
                log(f"  {n}/{len(rows)}")
    ranges.executemany("UPDATE taxon_range SET min_lon = ?, min_lat = ?, max_lon = ?, max_lat = ?, shape = ? "
                       "WHERE taxon_id = ?", updates)
    ranges.commit()

    aquatic = {tid for tid, group, cls, lifestyle in connection.execute(
        "SELECT t.id, t.iconic_group, t.class, tt.lifestyle FROM taxon t JOIN taxon_trait tt ON tt.taxon_id = t.id")
        if fully_aquatic(group, cls, lifestyle)}
    traits = {tid for (tid,) in connection.execute("SELECT taxon_id FROM taxon_trait")}
    rows = [(tid, blob, quantum, by_taxon[tid]) for tid, blob in ranges.execute("SELECT taxon_id, shape FROM taxon_range")
            if by_taxon.get(tid) in ("land", "sea") and tid not in aquatic and tid in traits]
    log(f"Measuring biomes of {len(rows)} land and sea ranges again")
    biome_updates = []
    with multiprocessing.get_context("fork").Pool(jobs) as pool:
        for tid, shares in pool.imap_unordered(_measure_job, rows, chunksize=64):
            text = ",".join(f"{k}:{v}" for k, v in shares.items()) if shares else None
            biome_updates.append((text, tid))
    connection.executemany("UPDATE taxon_trait SET biomes = ? WHERE taxon_id = ?", biome_updates)
    connection.commit()
    counts["biomes measured again"] = len(biome_updates)
    return counts


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", file=sys.stderr, flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("database", type=Path)
    parser.add_argument("--ranges", type=Path, help="AnimalRanges.sqlite (default: next to the catalog)")
    parser.add_argument("--countries", type=Path, default=CACHE / "ne_10m_admin_0_countries.zip")
    parser.add_argument("--raster", type=Path, default=CACHE / "traits" / f"biome_raster_{GRID}.npy",
                        help="Biome raster written by build_traits.py")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    args = parser.parse_args()
    ranges_path = args.ranges or args.database.with_name("AnimalRanges.sqlite")
    sys.path.insert(0, str(HERE))
    raster = np.load(args.raster)
    ranges = sqlite3.connect(ranges_path.resolve().as_uri() + "?mode=rw", uri=True)
    with sqlite3.connect(args.database.resolve().as_uri() + "?mode=rw", uri=True) as connection:
        for key, n in sorted(apply_land_sea(connection, ranges, raster, args.countries, args.jobs).items()):
            log(f"  {key}: {n}")
    ranges.execute("INSERT OR REPLACE INTO meta VALUES ('land_sea_coast_deg', ?)", (str(COAST_DEG),))
    ranges.commit()
    ranges.execute("VACUUM")
    ranges.close()


if __name__ == "__main__":
    main()
