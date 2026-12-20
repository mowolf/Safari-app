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


def kmeans_1d(values, k, iterations=10):
    """1-D k-means (Lloyd, quantile start), like Core ML's per-group palette."""
    centroids = np.quantile(values, (np.arange(k) + 0.5) / k)
    for _ in range(iterations):
        centroids = np.unique(centroids)
        edges = (centroids[1:] + centroids[:-1]) / 2
        labels = np.searchsorted(edges, values)
        sums = np.bincount(labels, weights=values, minlength=len(centroids))
        counts = np.bincount(labels, minlength=len(centroids))
        centroids = np.where(counts > 0, sums / np.maximum(counts, 1), centroids)
    edges = (centroids[1:] + centroids[:-1]) / 2
    return centroids[np.searchsorted(edges, values)]


def palettize_(module, bits, group=16):
    """Simulates per-grouped-channel palettization: each group of `group` output channels
    shares a 2^bits palette. Weights whose first axis isn't divisible stay as they are
    (Core ML skips them too)."""
    k = 2 ** bits
    for name, p in module.named_parameters():
        if p.dim() < 2 or p.numel() < 2048 or p.shape[0] % group:
            continue
        w = p.detach().numpy().astype(np.float64)
        flat = w.reshape(p.shape[0], -1)
        out = np.empty_like(flat)
        for g in range(0, p.shape[0], group):
            block = flat[g:g + group]
            out[g:g + group] = kmeans_1d(block.ravel(), k).reshape(block.shape)
        p.data = torch.from_numpy(out.reshape(w.shape).astype(np.float32))


def linear8_(module):
    """Simulates per-output-channel symmetric int8 weight quantization
    (coremltools linear_quantize_weights, mode linear_symmetric)."""
    for name, p in module.named_parameters():
        if p.dim() < 2 or p.numel() < 2048:
            continue
        w = p.detach()
        flat = w.reshape(w.shape[0], -1)
        scale = flat.abs().amax(dim=1, keepdim=True).clamp_min(1e-12) / 127
        p.data = (torch.round(flat / scale).clamp(-127, 127) * scale).reshape(w.shape)


def main():
    a = argparse.ArgumentParser()
    a.add_argument("items", type=Path)
    a.add_argument("out", type=Path)
    a.add_argument("--bits", type=int, nargs="+", default=[16, 6, 4],
                   help="16 = float, 1-8 = palettized, 108 = linear int8")
    args = a.parse_args()
    items = json.loads(args.items.read_text())
    base = args.items.parent
    model, _ = load_model()
    out = {"taxon_ids": np.array([i["taxon_id"] for i in items])}
    crops = [load_image(base / i["dir"] / f"{i['obs_id']}.jpg", "crop") for i in items]
    for bits in args.bits:
        visual = copy.deepcopy(model.visual)
        if bits == 108:
            linear8_(visual)
        elif bits < 16:
            t = time.time()
            palettize_(visual, bits)
            print(f"palettized {bits} bits in {time.time() - t:.0f}s", flush=True)
        else:
            squash = [load_image(base / i["dir"] / f"{i['obs_id']}.jpg", "squash") for i in items]
            out["squash16"] = encode_images(visual, squash)
        out["crop_linear8" if bits == 108 else f"crop{bits}"] = encode_images(visual, crops)
        print("embedded", bits, flush=True)
        np.savez(args.out, **out)


if __name__ == "__main__":
    main()
