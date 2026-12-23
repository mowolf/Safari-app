#!/usr/bin/env python3
"""Accuracy of photo identification as the app scores it (PhotoIdentification.swift): the
visual match plus observation counts worldwide, in the country and near the place, and the range
maps. Uses the app's own tables, and photos from fetch_context_set.py in its folder:

    python3 eval_context.py embed eval/context        # needs torch; about 0.5 s per photo
    python3 eval_context.py candidates eval/context   # the 150 best looking species per kingdom
    python3 eval_context.py nearby eval/context       # iNaturalist counts, about 50 photos a minute
    python3 eval_context.py report eval/context

A photo's own observation is taken out of the counts, or the right species would always have one.
"""
import json, pickle, sqlite3, struct, sys, time, urllib.parse
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
RESOURCES = HERE.parents[1] / "AnimalGuide/Resources"
CANDIDATES, LEADING, TOLERANCE = 150, 60, 0.3


def table(path):
    """(projection, ids, observations, rows) of a species table written by export_table.py."""
    data = path.read_bytes()
    _, n, d, e = struct.unpack("<IIII", data[4:20])
    parts, offset = [], 20
    for kind, count in (("<f4", e * d), ("<i4", n), ("<u4", n), ("<f4", n), ("i1", n * d)):
        parts.append(np.frombuffer(data, kind, count, offset))
        offset += parts[-1].nbytes
    projection, ids, observations, scales, rows = parts
    return projection.reshape(e, d), ids, observations, rows.reshape(n, d).astype(np.float32) * scales[:, None]


def embed(folder):
    from common import encode_images, load_image, load_model
    items = json.loads((folder / "items.json").read_text())
    model, _ = load_model()
    images = [load_image(folder / f"{i['obs_id']}.jpg") for i in items]
    np.savez(folder / "embeddings.npz", ids=[i["obs_id"] for i in items], emb=encode_images(model.visual, images))


def candidates_of(job):
    import shapely
    from build_traits import decode_range
    folder, part, parts = job
    stored = np.load(folder / "embeddings.npz")
    embeddings = dict(zip(stored["ids"].tolist(), stored["emb"]))
    items = [i for i in json.loads((folder / "items.json").read_text()) if i["obs_id"] in embeddings][part::parts]
    images = np.stack([embeddings[i["obs_id"]] for i in items])
    # Place ids are ints; other entries are "byname" flags (True, which equals 1, the USA).
    places = json.loads((HERE.parent / ".cache/inat_country_places.json").read_text())
    region_of = {v: k for k, v in places.items() if type(v) is int}
    rows = [{"item": i, "candidates": []} for i in items]
    for name in ("Animal", "Plant"):
        projection, ids, observations, species = table(RESOURCES / f"{name}Embeddings.bin")
        queries = images @ projection
        cosines = queries / np.linalg.norm(queries, axis=1, keepdims=True) @ species.T
        catalog = sqlite3.connect(RESOURCES / f"{name}Guide.sqlite")
        ranges = sqlite3.connect(RESOURCES / f"{name}Ranges.sqlite")
        quantum = float(ranges.execute("SELECT value FROM meta WHERE key = 'quantum'").fetchone()[0])
        domestic = ({t for t, in catalog.execute("SELECT id FROM taxon WHERE domestic = 1")}
                    if name == "Animal" else set())
        for row, cosine in zip(rows, cosines):
            item = row["item"]
            point = shapely.Point(item["lon"], item["lat"])
            region = next((region_of[p] for p in item["place_ids"] if p in region_of), None)
            for j in np.argpartition(-cosine, CANDIDATES)[:CANDIDATES]:
                taxon = int(ids[j])
                shape = ranges.execute("SELECT min_lon, min_lat, max_lon, max_lat, shape FROM taxon_range "
                                       "WHERE taxon_id = ?", (taxon,)).fetchone()
                in_range = None
                if shape:
                    in_range = (shape[0] - TOLERANCE <= point.x <= shape[2] + TOLERANCE
                                and shape[1] - TOLERANCE <= point.y <= shape[3] + TOLERANCE
                                and any(shapely.make_valid(shapely.Polygon(r[0], [h for h in r[1:] if len(h) > 2]))
                                        .distance(point) <= TOLERANCE
                                        for r in decode_range(shape[4], quantum) if len(r[0]) > 2))
                country = region and catalog.execute(
                    "SELECT rt.observation_count FROM region_taxon rt JOIN region r ON r.key = rt.region_key "
                    "WHERE rt.taxon_id = ? AND r.id = ?", (taxon, region)).fetchone()
                row["candidates"].append({
                    "taxon": taxon, "cosine": float(cosine[j]), "worldwide": int(observations[j]), "range": in_range,
                    "lives": None if region is None else country is not None,
                    "country": country[0] if country else 0, "domestic": taxon in domestic})
    return rows


def nearby(folder, rows):
    from fetch_eval_set import get
    path = folder / "nearby.json"
    known = json.loads(path.read_text()) if path.exists() else {}

    def counts(row):
        item, month = row["item"], row["item"]["month"]
        base = visual_and_range(row) + 0.5 * np.log1p([c["worldwide"] for c in row["candidates"]])
        query = {"taxon_id": ",".join(str(row["candidates"][j]["taxon"]) for j in np.argsort(-base)[:LEADING]),
                 "lat": f"{item['lat']:.4f}", "lng": f"{item['lon']:.4f}", "radius": 50, "verifiable": "true",
                 "per_page": 200, "month": f"{(month + 10) % 12 + 1},{month},{month % 12 + 1}"}
        data = json.loads(get("https://api.inaturalist.org/v1/observations/species_counts?" + urllib.parse.urlencode(query)))
        time.sleep(2)
        return str(item["obs_id"]), {r["taxon"]["id"]: r["count"] for r in data["results"]}

    with ThreadPoolExecutor(3) as pool:
        for n, (key, value) in enumerate(pool.map(counts, [r for r in rows if str(r["item"]["obs_id"]) not in known])):
            known[key] = value
            if n % 25 == 0:
                path.write_text(json.dumps(known))
                print(n, flush=True)
    path.write_text(json.dumps(known))


def visual_and_range(row):
    result = []
    for c in row["candidates"]:
        fine = c["range"] is True or (c["range"] is None and c["lives"] is not False)
        result.append(100 * c["cosine"] + (0 if fine else np.log(0.01 if c["lives"] is False else 0.3)))
    return np.array(result)


def report(folder, rows):
    near = json.loads((folder / "nearby.json").read_text()) if (folder / "nearby.json").exists() else {}
    prepared = []
    for row in rows:
        c, truth = row["candidates"], row["item"]["taxon_id"]
        own = np.array([x["taxon"] == truth for x in c])
        domestic = np.array([x["domestic"] for x in c])
        fixed, worldwide = visual_and_range(row), np.log1p([x["worldwide"] for x in c])
        leading = np.zeros(len(c), bool)
        leading[np.argsort(-(fixed + 0.5 * worldwide))[:LEADING]] = True

        def prior(counts):
            """log(1 + n), domestic animals with the best count of the leading wild ones."""
            counts = np.maximum(np.array(counts, float) - own, 0)
            counts[domestic] = counts[leading & ~domestic].max(initial=0)
            return np.log1p(counts)

        found = near.get(str(row["item"]["obs_id"]), {})
        country = prior([x["country"] for x in c]) if c[0]["lives"] is not None else None
        prepared.append((own, fixed, worldwide, country, leading * prior([found.get(str(x["taxon"]), 0) for x in c])))

    def ranks(world, land, close):
        result = []
        for own, fixed, worldwide, country, around in prepared:
            score = fixed + close * around + (world * worldwide + land * country if country is not None else 0.5 * worldwide)
            result.append((score > score[own][0]).sum() if own.any() else 10**9)
        return np.array(result)

    print(f"{len(rows)} photos")
    for name, weights in (("offline, worldwide counts", (0.5, 0, 0)), ("offline, the country's counts", (0, 0.4, 0)),
                          ("online, worldwide counts", (0.5, 0, 0.5)), ("online, the country's counts", (0, 0.1, 1))):
        if weights[2] and not near:
            continue
        r = ranks(*weights)
        print(f"  {name:32s} world/country/nearby {weights}  top1 {np.mean(r < 1) * 100:.1f}%  top5 {np.mean(r < 5) * 100:.1f}%")


def main():
    step, folder = sys.argv[1], Path(sys.argv[2])
    if step == "embed":
        return embed(folder)
    path = folder / "candidates.pkl"
    if step == "candidates":
        with ProcessPoolExecutor(4) as pool:
            rows = [r for part in pool.map(candidates_of, [(folder, i, 4) for i in range(4)]) for r in part]
        return path.write_bytes(pickle.dumps(rows))
    rows = pickle.loads(path.read_bytes())
    {"nearby": nearby, "report": report}[step](folder, rows)


if __name__ == "__main__":
    main()
