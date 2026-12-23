#!/usr/bin/env python3
"""Top-1/top-5 accuracy of photo identification on the evaluation set: visual score alone,
plus the commonness prior, plus the country prior (as the app combines them), for each
image-embedding variant and table format.

    python3 eval_accuracy.py eval/animals_all.json eval/image_emb.npz animals.npz \\
        --database ../../AnimalGuide/Resources/AnimalGuide.sqlite --places ../.cache/inat_country_places.json
"""
import argparse, json, sqlite3, sys
from collections import defaultdict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from export_table import pack, unpack


def ranks(logits, truth_rows):
    order = np.argsort(-logits, axis=1)
    return np.array([np.where(order[i] == t)[0][0] if t >= 0 else 10**9 for i, t in enumerate(truth_rows)])


def report(name, r):
    print(f"  {name:38s} top1 {np.mean(r < 1) * 100:5.1f}%  top5 {np.mean(r < 5) * 100:5.1f}%  top10 {np.mean(r < 10) * 100:5.1f}%")


def main():
    a = argparse.ArgumentParser()
    a.add_argument("items", type=Path)
    a.add_argument("images", type=Path)
    a.add_argument("table", type=Path)
    a.add_argument("--database", type=Path, required=True)
    a.add_argument("--places", type=Path, required=True)
    a.add_argument("--dims", type=int, nargs="*", default=[0, 384, 256])
    args = a.parse_args()
    items = json.loads(args.items.read_text())
    imgs = np.load(args.images)
    tab = np.load(args.table)
    ids, emb = tab["ids"], tab["emb"]
    row_of = {int(t): i for i, t in enumerate(ids)}
    truth = np.array([row_of.get(i["taxon_id"], -1) for i in items])
    print(f"{len(items)} photos, {np.sum(truth < 0)} not in the table")

    db = sqlite3.connect(args.database)
    obs = dict(db.execute("SELECT id, observation_count FROM taxon"))
    log_obs = np.log1p(np.array([obs.get(int(t), 0) for t in ids], dtype=np.float32))
    # Country presence: region_taxon of the photo's country (via iNaturalist place ids).
    places = json.loads(args.places.read_text())
    place_to_region = {v: k for k, v in places.items() if type(v) is int}  # (not the "byname" flags, which are True)
    presence = defaultdict(set)
    for rid, tid in db.execute("SELECT r.id, rt.taxon_id FROM region_taxon rt JOIN region r ON r.key = rt.region_key "
                               "WHERE r.kind = 'country'"):
        presence[rid].add(tid)
    country_mask = np.zeros((len(items), len(ids)), dtype=bool)
    known = 0
    for k, item in enumerate(items):
        regions = [place_to_region[p] for p in item["place_ids"] if p in place_to_region]
        if regions:
            known += 1
            present = presence[regions[0]]
            country_mask[k] = np.fromiter((int(t) in present for t in ids), bool, len(ids))
    print(f"country known for {known} photos")

    for variant in [k for k in imgs.files if k != "taxon_ids"]:
        x = imgs[variant]
        for dims in args.dims:
            q, t = unpack(pack(ids, emb, log_obs, dims), x)
            logits = 100 * q @ t.T
            print(f"{variant} / {'768 float' if dims == -1 else ('768 int8' if dims == 0 else f'PCA {dims} int8')}")
            report("visual only", ranks(logits, truth))
            for alpha in (0.25, 0.5):
                report(f"+ commonness a={alpha}", ranks(logits + alpha * log_obs, truth))
            for alpha, out in ((0.5, np.log(0.01)), (0.5, np.log(0.001)), (0.25, np.log(0.01))):
                prior = np.where(country_mask, 0.0, out)
                report(f"+ commonness {alpha} + country (out {np.exp(out):g})", ranks(logits + alpha * log_obs + prior, truth))


if __name__ == "__main__":
    main()
