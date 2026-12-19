#!/usr/bin/env python3
"""Embeds the evaluation photos with the float model and with simulated palettization
(the same k-means per-grouped-channel compression convert_coreml.py applies), so the
accuracy cost of compressing the Core ML model can be measured without a device.

    python3 eval_images.py eval/animals_all.json eval/image_emb.npz --bits 16 6 4
"""
import argparse, copy, json, sys, time
from pathlib import Path

import numpy as np
import torch

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import encode_images, load_image, load_model


def palettize_(module, bits, group=16):
    from coremltools.optimize.coreml._quantization_passes import palettize_weights
    from coremltools.optimize import _utils as optimize_utils
    for name, p in module.named_parameters():
        if p.dim() < 2 or p.numel() < 2048:
            continue
        w = p.detach().numpy().astype(np.float32)
        params = palettize_weights.grouped_channelwise_compress(w, "KMEANS", bits, 0, group, None, 1, 4)
        if params is None:  # not divisible into groups: Core ML leaves it uncompressed too
            continue
        dense = optimize_utils.lut_to_dense(params.indices, params.lut, params.vector_axis)
        p.data = torch.from_numpy(dense.reshape(w.shape).astype(np.float32))


def main():
    a = argparse.ArgumentParser()
    a.add_argument("items", type=Path)
    a.add_argument("out", type=Path)
    a.add_argument("--bits", type=int, nargs="+", default=[16, 6, 4])
    args = a.parse_args()
    items = json.loads(args.items.read_text())
    base = args.items.parent
    model, _ = load_model()
    out = {"taxon_ids": np.array([i["taxon_id"] for i in items])}
    crops = [load_image(base / i["dir"] / f"{i['obs_id']}.jpg", "crop") for i in items]
    for bits in args.bits:
        visual = copy.deepcopy(model.visual)
        if bits < 16:
            t = time.time()
            palettize_(visual, bits)
            print(f"palettized {bits} bits in {time.time() - t:.0f}s", flush=True)
        else:
            squash = [load_image(base / i["dir"] / f"{i['obs_id']}.jpg", "squash") for i in items]
            out["squash16"] = encode_images(visual, squash)
        out[f"crop{bits}"] = encode_images(visual, crops)
        print("embedded", bits, flush=True)
        np.savez(args.out, **out)


if __name__ == "__main__":
    main()
