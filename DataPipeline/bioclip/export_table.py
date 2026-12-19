#!/usr/bin/env python3
"""Packs make_embeddings.py output into the app's species table (see SpeciesEmbeddingTable
in SpeciesClassifier.swift): optional PCA projection to fewer dimensions, rows
L2-normalized and stored as int8 with one float32 scale each.

    python3 export_table.py animals.npz ../../AnimalGuide/Resources/AnimalEmbeddings.bin \\
        --database ../../AnimalGuide/Resources/AnimalGuide.sqlite --dims 256
"""
import argparse, sqlite3, struct
from pathlib import Path

import numpy as np


def pca(emb, dims):
    """[768 × dims] projection: the top principal directions of the species embeddings
    (not centered, so cosines between normalized vectors are approximated directly)."""
    sample = emb[np.random.default_rng(0).choice(len(emb), min(len(emb), 60000), replace=False)]
    _, _, vt = np.linalg.svd(sample, full_matrices=False)
    return vt[:dims].T.astype(np.float32)


def pack(ids, emb, log_obs, dims):
    """(projection or None, ids, scales, int8 rows) — dims 0 keeps 768, -1 keeps float."""
    proj = pca(emb, dims) if dims > 0 else None
    rows = emb @ proj if proj is not None else emb.copy()
    rows /= np.linalg.norm(rows, axis=1, keepdims=True) + 1e-12
    if dims == -1:
        return proj, ids, np.ones(len(rows), np.float32), rows
    scales = np.abs(rows).max(axis=1) / 127.0
    q = np.round(rows / scales[:, None]).astype(np.int8)
    return proj, ids, scales.astype(np.float32), q


def unpack(packed, images):
    """Queries and dequantized rows as the app computes them."""
    proj, ids, scales, q = packed
    rows = q.astype(np.float32) * scales[:, None]
    x = images @ proj if proj is not None else images
    x = x / np.linalg.norm(x, axis=1, keepdims=True)
    return x, rows


def write(path, packed, observations):
    proj, ids, scales, q = packed
    n, d = q.shape
    e = proj.shape[0] if proj is not None else 0
    with open(path, "wb") as f:
        f.write(b"BCLP" + struct.pack("<IIII", 1, n, d, e))
        if proj is not None:
            f.write(proj.astype("<f4").tobytes())
        f.write(np.asarray(ids, "<i4").tobytes())
        f.write(np.asarray(observations, "<u4").tobytes())
        f.write(scales.astype("<f4").tobytes())
        f.write(q.tobytes())


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("embeddings", type=Path)
    a.add_argument("out", type=Path)
    a.add_argument("--database", type=Path, required=True)
    a.add_argument("--dims", type=int, default=256, help="PCA dimensions (0 = keep all 768)")
    args = a.parse_args()
    data = np.load(args.embeddings)
    ids, emb = data["ids"], data["emb"]
    obs = dict(sqlite3.connect(args.database).execute("SELECT id, observation_count FROM taxon"))
    observations = np.array([min(obs.get(int(t), 0), 2**32 - 1) for t in ids], dtype=np.uint32)
    packed = pack(ids, emb, None, args.dims)
    write(args.out, packed, observations)
    print(f"wrote {args.out} ({args.out.stat().st_size / 1e6:.1f} MB, {len(ids)} species, {packed[3].shape[1]} dims)")


if __name__ == "__main__":
    main()
