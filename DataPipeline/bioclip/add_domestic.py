#!/usr/bin/env python3
"""Appends domestic animals to the app's animal embedding table, so photo identification
can name a pet cat or a cow even though the catalog leaves domestic animals out
(domestic_animals.tsv). The app lists them as "Domestic animal · not in the guide";
their names are in DomesticAnimal.swift, keep the two lists in sync.

Uses the table's existing PCA projection and int8 packing (export_table.py), so the other
rows stay as they are. Rows whose id is already in the table are replaced.

    python3 add_domestic.py domestic_animals.json ../../AnimalGuide/Resources/AnimalEmbeddings.bin

domestic_animals.json: [{"id", "name", "obs", "tax": [kingdom, phylum, class, order,
family, genus, epithet], "en"}], from the iNaturalist API.
"""
import argparse, json, struct, sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import encode_texts, load_model, prompt_name, TEMPLATES
from export_table import write


def read_table(path):
    data = path.read_bytes()
    assert data[:4] == b"BCLP"
    version, n, d, e = struct.unpack("<IIII", data[4:20])
    off = 20
    proj = np.frombuffer(data, "<f4", e * d, off).reshape(e, d) if e else None
    off += e * d * 4
    ids = np.frombuffer(data, "<i4", n, off); off += 4 * n
    obs = np.frombuffer(data, "<u4", n, off); off += 4 * n
    scales = np.frombuffer(data, "<f4", n, off); off += 4 * n
    q = np.frombuffer(data, np.int8, n * d, off).reshape(n, d)
    return proj, ids.copy(), obs.copy(), scales.copy(), q.copy()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("animals", type=Path)
    p.add_argument("table", type=Path)
    a = p.parse_args()

    animals = json.loads(a.animals.read_text())
    model, tokenizer = load_model()
    names = [prompt_name(x["tax"], x.get("en") or "") for x in animals]
    emb = encode_texts(model, tokenizer, names, TEMPLATES)

    proj, ids, obs, scales, q = read_table(a.table)
    rows = emb @ proj if proj is not None else emb
    rows /= np.linalg.norm(rows, axis=1, keepdims=True)
    new_scales = np.abs(rows).max(axis=1) / 127.0
    new_q = np.round(rows / new_scales[:, None]).astype(np.int8)

    new_ids = np.array([x["id"] for x in animals], np.int32)
    keep = ~np.isin(ids, new_ids)
    ids = np.concatenate([ids[keep], new_ids])
    obs = np.concatenate([obs[keep], np.array([x["obs"] for x in animals], np.uint32)])
    scales = np.concatenate([scales[keep], new_scales.astype(np.float32)])
    q = np.concatenate([q[keep], new_q])
    write(a.table, (proj, ids, scales, q), obs)
    print(f"{a.table.name}: {len(ids)} rows ({len(new_ids)} domestic, {(~keep).sum()} replaced)")


if __name__ == "__main__":
    main()
