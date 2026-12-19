#!/usr/bin/env python3
"""BioCLIP 2 text embeddings for every species of a catalog (AnimalGuide.sqlite or PlantGuide.sqlite).

Species found in the official TreeOfLife-200M embeddings (by genus + epithet, kingdom
preferred) use those (80-template average). The others (mostly iNaturalist names that
differ from GBIF's) are encoded here with the same prompt, "<kingdom> <phylum> <class>
<order> <family> <genus> <epithet> with common name <name>", and one template.

Writes <out>.npz with `ids` (int32) and `emb` (float32, [n, 768]); export_table.py packs it
for the app.

    python3 make_embeddings.py ../../AnimalGuide/Resources/AnimalGuide.sqlite animals.npz \\
        --official txt_emb_bioclip-2.json txt_emb_bioclip-2.npy
"""
import argparse, collections, json, sys, time
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import catalog_taxa, encode_texts, kingdom_for_group, load_model, prompt_name, TEMPLATES


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("database", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--official", nargs=2, type=Path, metavar=("NAMES_JSON", "EMB_NPY"))
    p.add_argument("--templates", type=int, default=1)
    a = p.parse_args()

    taxa = catalog_taxa(a.database, kingdom_for_group)
    emb = np.zeros((len(taxa), 768), dtype=np.float32)
    done = np.zeros(len(taxa), dtype=bool)
    if a.official:
        names = json.load(open(a.official[0]))
        official = np.load(a.official[1], mmap_mode="r")
        index = collections.defaultdict(list)
        for i, (tax, _) in enumerate(names):
            if len(tax) >= 7 and tax[6]:
                index[f"{tax[5]} {tax[6]}".lower()].append((i, tax[0]))
        picks = []
        for row, (tid, tax, common, group, obs) in enumerate(taxa):
            cands = index.get(f"{tax[5]} {tax[6]}".lower())
            if cands:
                same = [i for i, k in cands if k == tax[0]]
                picks.append((row, (same or [cands[0][0]])[0]))
        cols = np.array([c for _, c in picks])
        order = np.argsort(cols)
        for start in range(0, len(order), 20000):
            sel = order[start:start + 20000]
            block = np.asarray(official[:, cols[sel]]).T
            ok = np.linalg.norm(block, axis=1) > 0.5  # a few official columns are empty
            rows = np.array([picks[k][0] for k in sel])
            emb[rows[ok]] = block[ok]
            done[rows[ok]] = True
        print(f"{done.sum()} of {len(taxa)} from the official embeddings", flush=True)
    missing = np.flatnonzero(~done)
    if len(missing):
        model, tok = load_model()
        print(f"encoding {len(missing)} species", flush=True)
        t = time.time()
        for start in range(0, len(missing), 2000):
            rows = missing[start:start + 2000]
            emb[rows] = encode_texts(model, tok, [prompt_name(taxa[r][1], taxa[r][2]) for r in rows],
                                     TEMPLATES[:a.templates])
            print(f"  {start + len(rows)}/{len(missing)} ({time.time() - t:.0f}s)", flush=True)
    np.savez(a.out, ids=np.array([t[0] for t in taxa], dtype=np.int32), emb=emb)
    print("wrote", a.out)


if __name__ == "__main__":
    main()
