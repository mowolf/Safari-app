#!/usr/bin/env python3
"""Clips the range maps of land species to land plus a coastal strip, in place.

iNaturalist's geomodel range maps are made of H3 cells (~1,770 km² each, ~22 km edges)
and for widespread land animals cover a lot of open ocean: the house mouse's map was
71 % sea, and about 2,400 land mammals, reptiles, amphibians, insects and arachnids had
30 % sea or more (brown rat, house fly, house gecko, honey bee …). Everything reading the
shapes inherits that: biomes, "lives here" for a pinned place at sea, photo
identification's location prior and the drawn map.

This step intersects the range of every species that certainly lives on land with the
Natural Earth 1:10m land (the country polygons already used by build_database.py; they
include the big lakes except the Caspian Sea) grown by --buffer-km (default 20 km, about
one H3 cell: coastal cells, beaches, mangroves, estuaries and islets too small for the
1:10m coastline stay in the range, the open sea goes). The buffer is measured in km at
each latitude, and the land wraps around the antimeridian, so shapes spanning ±180° are
clipped like the others.

Not clipped (conservative: when unsure, the shape stays as it is):
- every group not listed in LAND_GROUPS (fish, most molluscs, crustaceans, corals …); of
  those only land snails, millipedes, centipedes, springtails, velvet worms and earthworms
  are clipped;
- taxa whose habitats (taxon_trait.habitats) include sea or reef (shore animals with a
  "coast" habitat, such as the stable fly or flying foxes, are clipped: the strip keeps
  their shore);
- marine groups in MARINE_TAXA (whales, seals, sea otters, polar bear, sirenians, sea
  turtles, sea snakes, marine iguana, saltwater crocodile, seabirds, shorebirds, ducks and
  geese, grebes, loons, sea skaters, marine mites; seagrasses for plants);
- ranges that would vanish (none in the 2.36 data), and with --min-land those with less
  of their area on land than that. It is off: the ~170 land animals under 10 % on land
  are island species (Seychelles, Ryukyu, Lesser Antilles …) whose maps are mostly the
  sea around their islands; they keep their islands plus the strip.

For animals the Antarctic continent (south of 60° S) is taken out of the land for every
clipped range that also reaches north of it: ranges closed through the South Pole cover it
(an Arctic butterfly had 58 % of its map there), and no land animal of the catalog lives
there. Plants keep it (Antarctic hair grass, mosses and lichens of the Antarctic Peninsula).

Plants and fungi have no habitat data; only the seagrasses are kept as they are.

Run after update_ranges.py and before build_traits.py (whose biomes measure the shapes):

    python3 clip_ranges.py animals ../AnimalGuide/Resources/AnimalGuide.sqlite \\
        ../AnimalGuide/Resources/AnimalRanges.sqlite --cache .cache
    python3 clip_ranges.py plants ../AnimalGuide/Resources/PlantGuide.sqlite \\
        ../AnimalGuide/Resources/PlantRanges.sqlite --cache .cache
    python3 build_traits.py --biomes-only

Clipped shapes are encoded with keep_islands (small islands stay in a continental range)
and simplified by at most 3/4 of the strip, so a coastline never moves inland past the
land. That makes the files bigger (AnimalRanges 59 -> 74 MB, PlantRanges 45 -> 66 MB).
A second run changes little. The ranges file records the strip in its meta table
(`clipped_to_land_km`), which makes build_traits.py leave out sea from those biomes.
"""
import argparse, math, multiprocessing, sqlite3
from collections import Counter
from pathlib import Path

import numpy as np
import shapely

from build_database import COUNTRIES_URL, download, encode_range, load_countries, log
from build_traits import GRID, build_biome_raster, decode_range, fetch

LAND_GROUPS = {
    "animals": {"Mammalia", "Aves", "Reptilia", "Amphibia", "Insecta", "Arachnida"},
    "plants": {"FloweringPlants", "Conifers", "Ferns", "Mosses", "Lichens", "Fungi"},
}
# Land animals of the other groups, by (rank, name).
LAND_TAXA = {
    ("order", "Stylommatophora"),       # land snails and slugs
    ("class", "Diplopoda"), ("class", "Chilopoda"), ("class", "Symphyla"), ("class", "Pauropoda"),
    ("class", "Entognatha"), ("class", "Collembola"),
    ("class", "Udeonychophora"), ("class", "Onychophora"),   # velvet worms
    ("order", "Crassiclitellata"),      # earthworms
}
MARINE_HABITATS = {"sea", "reef"}
MARINE_TAXA = {
    # Mammals
    ("family", "Balaenidae"), ("family", "Balaenopteridae"), ("family", "Eschrichtiidae"),
    ("family", "Neobalaenidae"), ("family", "Cetotheriidae"), ("family", "Delphinidae"),
    ("family", "Phocoenidae"), ("family", "Monodontidae"), ("family", "Ziphiidae"),
    ("family", "Physeteridae"), ("family", "Kogiidae"), ("family", "Pontoporiidae"),
    ("family", "Iniidae"), ("family", "Platanistidae"), ("family", "Lipotidae"),
    ("order", "Sirenia"), ("family", "Phocidae"), ("family", "Otariidae"), ("family", "Odobenidae"),
    ("genus", "Enhydra"), ("species", "Lontra felina"), ("species", "Ursus maritimus"),
    # Reptiles
    ("family", "Cheloniidae"), ("family", "Dermochelyidae"), ("genus", "Hydrophis"),
    ("genus", "Laticauda"), ("genus", "Aipysurus"), ("genus", "Emydocephalus"), ("genus", "Hydrelaps"),
    ("genus", "Parahydrophis"), ("genus", "Ephalophis"), ("genus", "Microcephalophis"),
    ("genus", "Thalassophis"), ("genus", "Kolpophis"), ("genus", "Acalyptophis"), ("genus", "Astrotia"),
    ("genus", "Disteira"), ("genus", "Enhydrina"), ("genus", "Lapemis"), ("genus", "Pelamis"),
    ("genus", "Amblyrhynchus"), ("species", "Crocodylus porosus"), ("species", "Acrochordus granulatus"),
    # Birds: seabirds, and waders and waterfowl that winter or migrate along and off coasts
    ("order", "Sphenisciformes"), ("order", "Procellariiformes"), ("order", "Suliformes"),
    ("order", "Phaethontiformes"), ("order", "Gaviiformes"), ("order", "Charadriiformes"),
    ("order", "Anseriformes"), ("order", "Podicipediformes"), ("family", "Pelecanidae"),
    # Arthropods of the sea surface and the sea floor
    ("genus", "Halobates"), ("family", "Halacaridae"), ("family", "Pontomyiidae"),
    # Seagrasses
    ("family", "Zosteraceae"), ("family", "Posidoniaceae"), ("family", "Cymodoceaceae"),
    ("genus", "Halophila"), ("genus", "Thalassia"), ("genus", "Enhalus"),
}
WORLD = shapely.box(-180, -90, 180, 90)


def buffered_land(land, km: float):
    """Land grown by `km`, measured in km at every latitude (in 5° bands, x scaled by the
    band's cosine before buffering), wrapped across the antimeridian."""
    pieces = []
    for lat in range(-90, 90, 5):
        band = shapely.clip_by_rect(land, -180, lat, 180, lat + 5)
        if band.is_empty:
            continue
        # The band's edge nearest the equator, so the buffer is never less than `km`.
        c = max(math.cos(math.radians(min(abs(lat), abs(lat + 5)))), 0.05)
        scaled = shapely.transform(band, lambda xy: xy * np.array([c, 1.0]))
        grown = shapely.buffer(scaled, km / 111.32, quad_segs=4)
        pieces.append(shapely.transform(grown, lambda xy: xy / np.array([c, 1.0])))
    grown = shapely.union_all(pieces)
    wrapped = shapely.union_all([grown, shapely.transform(grown, lambda xy: xy + [360, 0]),
                                 shapely.transform(grown, lambda xy: xy - [360, 0])])
    return shapely.make_valid(shapely.intersection(wrapped, WORLD))


ANTARCTICA = shapely.box(-180, -90, 180, -60)
_MASK = None    # land + buffer, and the same without Antarctica; shared with the workers via fork
_RASTER = None  # build_traits' biome raster: 0 is sea (and the big lakes), as in the app's biomes


def decode(blob: bytes, quantum: float):
    polys = [shapely.Polygon(rings[0], [r for r in rings[1:] if len(r) >= 3])
             for rings in decode_range(blob, quantum) if len(rings[0]) >= 3]
    if not polys:
        return None
    return shapely.make_valid(shapely.MultiPolygon(polys) if len(polys) > 1 else polys[0])


def land_share(geom) -> float:
    """Share of the range on land, sampled on the biome raster like build_traits' biomes."""
    raster = _RASTER
    minx, miny, maxx, maxy = geom.bounds
    i0, i1 = max(0, int((minx + 180) / GRID)), min(raster.shape[1], int((maxx + 180) / GRID) + 1)
    j0, j1 = max(0, int((90 - maxy) / GRID)), min(raster.shape[0], int((90 - miny) / GRID) + 1)
    step = max(1, int(math.sqrt((i1 - i0) * (j1 - j0) / 40000)))
    gi, gj = np.meshgrid(np.arange(i0, i1, step), np.arange(j0, j1, step))
    xs, ys = -180 + GRID * (gi.ravel() + 0.5), 90 - GRID * (gj.ravel() + 0.5)
    shapely.prepare(geom)
    inside = shapely.contains_xy(geom, xs, ys)
    if not inside.any():
        return 1.0  # smaller than a raster cell: nothing to clip
    weights = np.cos(np.radians(ys[inside]))
    return float(weights[raster[gj.ravel()[inside], gi.ravel()[inside]] != 0].sum() / weights.sum())


def _clip(args):
    """(taxon id, land share before, land share after, encoded shape or None)"""
    tid, blob, quantum, clip, min_land, tolerance = args
    geom = decode(blob, quantum)
    if geom is None:
        return tid, None, None, None
    before = land_share(geom)
    if not clip or before < min_land:
        return tid, before, None, None
    # No land animal of the catalog lives on the Antarctic continent; ranges closed through
    # the South Pole (repair_polar) cover it, e.g. 30-60 % of some Arctic butterflies.
    mask = _MASK[0] if geom.bounds[3] < ANTARCTICA.bounds[3] else _MASK[1]
    if mask.contains(geom):  # already on land: left as it is
        return tid, before, before, None
    clipped = shapely.intersection(geom, shapely.clip_by_rect(mask, *geom.bounds))
    polys = [p for p in shapely.get_parts(clipped) if p.geom_type in ("Polygon", "MultiPolygon")]
    if not polys:
        return tid, before, None, None
    encoded = encode_range(shapely.make_valid(shapely.union_all(polys)), keep_islands=True,
                           max_tolerance=tolerance)
    if not encoded:
        return tid, before, None, None
    return tid, before, land_share(decode(encoded[1], quantum)), encoded


def land_taxa(kingdom: str, catalog: sqlite3.Connection) -> tuple[set[int], Counter]:
    """Ids of the taxa whose ranges are clipped, and why the others are not."""
    has_traits = catalog.execute("SELECT 1 FROM sqlite_master WHERE name = 'taxon_trait'").fetchone()
    habitats = dict(catalog.execute("SELECT taxon_id, habitats FROM taxon_trait")) if has_traits else {}
    columns = {row[1] for row in catalog.execute("PRAGMA table_info(taxon)")}
    domestic = "domestic" if "domestic" in columns else "0"
    keep, skipped = set(), Counter()
    for tid, name, group, cls, order, family, genus, is_domestic in catalog.execute(
            f'SELECT id, scientific_name, iconic_group, class, "order", family, genus, {domestic} FROM taxon'):
        ranks = {("class", cls), ("order", order), ("family", family), ("genus", genus), ("species", name)}
        if is_domestic:
            skipped["domestic"] += 1
        elif group not in LAND_GROUPS[kingdom] and not ranks & LAND_TAXA:
            skipped["not a land group"] += 1
        elif ranks & MARINE_TAXA:
            skipped["marine group"] += 1
        elif set((habitats.get(tid) or "").split(",")) & MARINE_HABITATS:
            skipped["sea or reef habitat"] += 1
        else:
            keep.add(tid)
    return keep, skipped


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("kingdom", choices=sorted(LAND_GROUPS))
    p.add_argument("catalog", type=Path, help="AnimalGuide.sqlite or PlantGuide.sqlite")
    p.add_argument("ranges", type=Path, help="the ranges file to clip in place")
    p.add_argument("--cache", type=Path, required=True,
                   help="holds ne_10m_admin_0_countries.zip and traits/ (build_traits' biome raster)")
    p.add_argument("--buffer-km", type=float, default=20.0, help="coastal strip kept around the land")
    p.add_argument("--min-land", type=float, default=0.0,
                   help="leave ranges with less of their area on land alone (default: clip all)")
    p.add_argument("--jobs", type=int, default=None)
    a = p.parse_args()

    global _MASK, _RASTER
    _, countries = load_countries(download(COUNTRIES_URL, a.cache / "ne_10m_admin_0_countries.zip"), 0.01)
    land = shapely.make_valid(shapely.union_all(countries))
    mask = shapely.simplify(buffered_land(land, a.buffer_km), 0.01, preserve_topology=True)
    _MASK = (mask, shapely.difference(mask, ANTARCTICA) if a.kingdom == "animals" else mask)
    shapely.prepare(_MASK)
    log(f"Land + {a.buffer_km:g} km: {shapely.get_num_coordinates(mask):,} points")
    traits = a.cache / "traits"
    _RASTER = build_biome_raster(fetch(traits, "ecoregions"), traits)

    catalog = sqlite3.connect(a.catalog)
    clip_ids, skipped = land_taxa(a.kingdom, catalog)
    log(f"{len(clip_ids):,} land taxa in the catalog; not clipped: {dict(skipped)}")
    names = dict(catalog.execute("SELECT id, scientific_name FROM taxon"))

    db = sqlite3.connect(a.ranges)
    quantum = float(dict(db.execute("SELECT key, value FROM meta")).get("quantum", 0.02))
    # Simplification may move a coastline inland by up to the tolerance: less than the strip.
    tolerance = 0.75 * a.buffer_km / 111.32
    rows = [(tid, blob, quantum, tid in clip_ids, a.min_land, tolerance)
            for tid, blob in db.execute("SELECT taxon_id, shape FROM taxon_range")]
    results = []
    with multiprocessing.get_context("fork").Pool(a.jobs) as pool:
        for n, result in enumerate(pool.imap_unordered(_clip, rows, chunksize=16), 1):
            results.append(result)
            if n % 10000 == 0:
                log(f"  {n:,}/{len(rows):,}")

    updates, mostly_sea, vanished = [], [], []
    sea_before = sea_after = 0
    for tid, before, after, encoded in results:
        if before is None:
            continue
        if tid not in clip_ids:
            continue
        if before < a.min_land:
            mostly_sea.append((tid, before))
            continue
        if after is None:
            vanished.append(tid)
            continue
        sea_before += before <= 0.7
        sea_after += after <= 0.7
        if encoded:
            updates.append((*encoded[0], encoded[1], tid))
    log(f"Clipped {len(updates):,} ranges (others of land taxa were inside the mask already); "
        f"land taxa with 30 % or more of the range at sea: {sea_before:,} before, {sea_after:,} after "
        f"(sea as in the biomes: the {a.buffer_km:g} km strip and big lakes count)")
    if a.min_land:
        log(f"  left alone, under {a.min_land:.0%} on land: {len(mostly_sea)} "
            f"{[(names.get(t), round(s, 2)) for t, s in sorted(mostly_sea, key=lambda x: x[1])[:40]]}")
    log(f"  left alone, nothing left after clipping: {len(vanished)} {[names.get(t) for t in vanished[:40]]}")
    db.executemany("UPDATE taxon_range SET min_lon = ?, min_lat = ?, max_lon = ?, max_lat = ?, shape = ? "
                   "WHERE taxon_id = ?", updates)
    db.execute("INSERT OR REPLACE INTO meta VALUES ('clipped_to_land_km', ?)", (f"{a.buffer_km:g}",))
    db.commit()
    db.execute("VACUUM")
    db.close()
    log(f"Wrote {a.ranges}")


if __name__ == "__main__":
    main()
