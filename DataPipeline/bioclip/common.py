"""Shared helpers for the BioCLIP scripts: model, text prompts, catalog taxa."""
from __future__ import annotations

import sqlite3
from pathlib import Path

import numpy as np
import open_clip
import torch
import torch.nn.functional as F
from PIL import Image

MODEL = "hf-hub:imageomics/bioclip-2"
# The first templates of OpenAI's ImageNet list (the official embeddings average all 80).
TEMPLATES = [
    "a photo of a {}.", "a bad photo of a {}.", "a photo of many {}.", "a close-up photo of a {}.",
    "a bright photo of a {}.", "a cropped photo of a {}.", "a good photo of a {}.", "a photo of the small {}.",
]
MEAN = np.array([0.48145466, 0.4578275, 0.40821073], dtype=np.float32)
STD = np.array([0.26862954, 0.26130258, 0.27577711], dtype=np.float32)


def load_model():
    model, _, _ = open_clip.create_model_and_transforms(MODEL)
    model.eval()
    return model, open_clip.get_tokenizer(MODEL)


def catalog_taxa(database: Path, kingdom_of=None):
    """[(taxon_id, [kingdom, phylum, class, order, family, genus, epithet], common name, group, observations)]"""
    rows = sqlite3.connect(database).execute(
        'SELECT id, scientific_name, phylum, class, "order", family, genus, common_name, iconic_group, '
        "observation_count FROM taxon").fetchall()
    result = []
    for tid, name, phylum, cls, order, family, genus, common, group, obs in rows:
        parts = name.split()
        epithet = parts[1] if len(parts) > 1 else ""
        kingdom = kingdom_of(group) if kingdom_of else "Animalia"
        result.append((tid, [kingdom, phylum or "", cls or "", order or "", family or "", genus or parts[0], epithet],
                       common or "", group, obs))
    return result


def kingdom_for_group(group: str) -> str:
    return "Fungi" if group in ("Fungi", "Lichens") else ("Plantae" if group in (
        "FloweringPlants", "Conifers", "Ferns", "Mosses") else "Animalia")


def prompt_name(taxonomy, common):
    name = " ".join(taxonomy)
    return f"{name} with common name {common}" if common else name


@torch.no_grad()
def encode_texts(model, tokenizer, names, templates=TEMPLATES, batch=256):
    """Average of the normalized template embeddings, normalized (as make_txt_embedding.py)."""
    out = np.zeros((len(names), 768), dtype=np.float32)
    per = max(1, batch // len(templates))
    for start in range(0, len(names), per):
        chunk = names[start:start + per]
        tokens = tokenizer([t.format(n) for n in chunk for t in templates])
        f = F.normalize(model.encode_text(tokens), dim=-1).reshape(len(chunk), len(templates), -1).mean(1)
        out[start:start + len(chunk)] = F.normalize(f, dim=-1).numpy()
    return out


def load_image(path, mode="crop"):
    """224x224 float32 CHW in 0...1: 'crop' = resize short side + center crop, 'squash' = resize."""
    img = Image.open(path).convert("RGB")
    if mode == "crop":
        w, h = img.size
        s = 224 / min(w, h)
        img = img.resize((max(224, round(w * s)), max(224, round(h * s))), Image.BICUBIC)
        w, h = img.size
        left, top = (w - 224) // 2, (h - 224) // 2
        img = img.crop((left, top, left + 224, top + 224))
    else:
        img = img.resize((224, 224), Image.BICUBIC)
    return np.asarray(img, dtype=np.float32).transpose(2, 0, 1) / 255.0


@torch.no_grad()
def encode_images(visual, arrays, batch=16):
    out = []
    for start in range(0, len(arrays), batch):
        x = torch.from_numpy(np.stack(arrays[start:start + batch]))
        x = (x - torch.from_numpy(MEAN).view(1, 3, 1, 1)) / torch.from_numpy(STD).view(1, 3, 1, 1)
        out.append(F.normalize(visual(x), dim=-1).numpy())
    return np.concatenate(out)
