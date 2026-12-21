#!/usr/bin/env python3
"""Appends species to an existing embedding table without rebuilding it: encodes them
with BioCLIP 2 (the prompt of make_embeddings.py, 8 templates) and packs them with the
table's PCA projection and int8 scaling (export_table.py), so the other rows stay as
they are. Rows whose id is already in the table are replaced.

For taxa added to the catalog after the table was made, e.g. the domestic animals
(domestic_taxa.py; the domestic chicken and other varieties have no official
TreeOfLife embedding):

    python3 add_embeddings.py ../../AnimalGuide/Resources/AnimalGuide.sqlite \
        ../../AnimalGuide/Resources/AnimalEmbeddings.bin --domestic
    python3 add_embeddings.py <catalog> <table> --ids 118552 47144

After a catalog rebuild (new iNaturalist ids from splits and renames), --sync encodes
every catalog taxon the table lacks, drops rows of taxa no longer in the catalog and
takes the observation counts from the catalog:

    python3 add_embeddings.py ../../AnimalGuide/Resources/PlantGuide.sqlite \
        ../../AnimalGuide/Resources/PlantEmbeddings.bin --sync
"""
import argparse, sqlite3, struct, sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import catalog_taxa, encode_texts, kingdom_for_group, load_model, prompt_name, TEMPLATES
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
    p.add_argument("catalog", type=Path)
    p.add_argument("table", type=Path)
    which = p.add_mutually_exclusive_group(required=True)
    which.add_argument("--domestic", action="store_true", help="every taxon with taxon.domestic = 1")
    which.add_argument("--ids", type=int, nargs="+")
    which.add_argument("--sync", action="store_true",
                       help="add the catalog taxa the table lacks and drop rows of taxa not in the catalog")
    a = p.parse_args()

    proj, old_ids, obs, scales, q = read_table(a.table)
    # As in make_embeddings.py: the prompt names the kingdom (plants, fungi, lichens too).
    catalog = catalog_taxa(a.catalog, kingdom_for_group)
    ids = set(a.ids or [])
    if a.domestic:
        ids = {tid for (tid,) in sqlite3.connect(a.catalog).execute("SELECT id FROM taxon WHERE domestic = 1")}
    if a.sync:
        catalog_ids = {t[0] for t in catalog}
        present = np.isin(old_ids, list(catalog_ids))
        print(f"dropping {(~present).sum()} rows of taxa not in {a.catalog.name}")
        old_ids, obs, scales, q = old_ids[present], obs[present], scales[present], q[present]
        counts = {t[0]: t[4] or 0 for t in catalog}
        obs = np.array([min(counts[int(t)], 2**32 - 1) for t in old_ids], np.uint32)
        ids = catalog_ids - set(old_ids.tolist())
    taxa = [t for t in catalog if t[0] in ids]
    missing = ids - {t[0] for t in taxa}
    if missing:
        raise SystemExit(f"not in {a.catalog.name}: {sorted(missing)}")
    print(f"encoding {len(taxa)} taxa")
    model, tokenizer = load_model()
    emb = encode_texts(model, tokenizer, [prompt_name(tax, common) for _, tax, common, _, _ in taxa], TEMPLATES)

    rows = emb @ proj if proj is not None else emb
    rows /= np.linalg.norm(rows, axis=1, keepdims=True)
    new_scales = np.abs(rows).max(axis=1) / 127.0
    new_q = np.round(rows / new_scales[:, None]).astype(np.int8)

    new_ids = np.array([t[0] for t in taxa], np.int32)
    keep = ~np.isin(old_ids, new_ids)
    out_ids = np.concatenate([old_ids[keep], new_ids])
    out_obs = np.concatenate([obs[keep], np.array([min(t[4] or 0, 2**32 - 1) for t in taxa], np.uint32)])
    out_scales = np.concatenate([scales[keep], new_scales.astype(np.float32)])
    out_q = np.concatenate([q[keep], new_q])
    write(a.table, (proj, out_ids, out_scales, out_q), out_obs)
    print(f"{a.table.name}: {len(out_ids)} rows ({len(new_ids)} added, {(~keep).sum()} of them replaced)")


if __name__ == "__main__":
    main()
