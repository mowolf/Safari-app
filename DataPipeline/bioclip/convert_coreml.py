#!/usr/bin/env python3
"""Converts the BioCLIP 2 image encoder (ViT-L/14) to a compressed Core ML package.

The package takes a 224x224 RGB image and returns the L2-normalized 768-dim image embedding.
CLIP's mean/std normalization is folded into the model, so the app passes the pixels as they
are. Species are scored on the device against precomputed text embeddings
(make_embeddings.py), so the text encoder never ships.

    python3 convert_coreml.py --out BioCLIP2Image.mlpackage --bits 6
"""
from __future__ import annotations

import argparse
import time
from pathlib import Path

import coremltools as ct
import numpy as np
import open_clip
import torch
import torch.nn.functional as F

MEAN = (0.48145466, 0.4578275, 0.40821073)
STD = (0.26862954, 0.26130258, 0.27577711)


class ImageEncoder(torch.nn.Module):
    def __init__(self, visual):
        super().__init__()
        self.visual = visual
        self.register_buffer("mean", torch.tensor(MEAN).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor(STD).view(1, 3, 1, 1))

    def forward(self, image):  # image: [1, 3, 224, 224] in 0...1
        x = (image - self.mean) / self.std
        return F.normalize(self.visual(x), dim=-1)


def load_encoder() -> ImageEncoder:
    model, _, _ = open_clip.create_model_and_transforms("hf-hub:imageomics/bioclip-2")
    model.eval()
    return ImageEncoder(model.visual).eval()


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", type=Path, default=Path("BioCLIP2Image.mlpackage"))
    p.add_argument("--bits", type=int, default=6, choices=[4, 6, 8, 16],
                   help="Weight palettization bits (16 = plain float16)")
    p.add_argument("--linear", action="store_true",
                   help="With --bits 8: per-channel linear int8 instead of k-means palettization "
                        "(near lossless; 6-bit palettization costs ~5 points of top-1)")
    p.add_argument("--group-size", type=int, default=16,
                   help="Channels per palette (per-grouped-channel palettization, iOS 18+)")
    args = p.parse_args()

    encoder = load_encoder()
    example = torch.rand(1, 3, 224, 224)
    with torch.no_grad():
        traced = torch.export.export(encoder, (example,)).run_decompositions({})
    t = time.time()
    mlmodel = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=(1, 3, 224, 224), scale=1 / 255.0,
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="embedding")],
        minimum_deployment_target=ct.target.iOS18,
        compute_precision=ct.precision.FLOAT16,
        convert_to="mlprogram",
    )
    print(f"converted in {time.time() - t:.0f}s")
    if args.bits == 8 and args.linear:
        config = ct.optimize.coreml.OptimizationConfig(
            global_config=ct.optimize.coreml.OpLinearQuantizerConfig(
                mode="linear_symmetric", dtype="int8", granularity="per_channel", weight_threshold=2048))
        t = time.time()
        mlmodel = ct.optimize.coreml.linear_quantize_weights(mlmodel, config)
        print(f"quantized to int8 in {time.time() - t:.0f}s")
    elif args.bits < 16:
        config = ct.optimize.coreml.OptimizationConfig(
            global_config=ct.optimize.coreml.OpPalettizerConfig(
                mode="kmeans", nbits=args.bits, granularity="per_grouped_channel",
                group_size=args.group_size, weight_threshold=2048))
        t = time.time()
        mlmodel = ct.optimize.coreml.palettize_weights(mlmodel, config)
        print(f"palettized to {args.bits} bits in {time.time() - t:.0f}s")
    mlmodel.short_description = "BioCLIP 2 image encoder: 224x224 RGB image -> L2-normalized 768-dim embedding"
    mlmodel.author = "Imageomics (BioCLIP 2, MIT License); converted for Animal Guide"
    mlmodel.license = "MIT"
    mlmodel.version = "bioclip-2"
    mlmodel.save(str(args.out))
    size = sum(f.stat().st_size for f in args.out.rglob("*") if f.is_file())
    print(f"saved {args.out} ({size / 1e6:.0f} MB)")


if __name__ == "__main__":
    main()
