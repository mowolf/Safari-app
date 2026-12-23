#!/usr/bin/env python3
"""How often each species is observed around a place, for photo identification without a
connection: `LocalCounts.bin`, from iNaturalist's open data (all observations with photos,
https://github.com/inaturalist/inaturalist-open-data).

    python3 local_counts.py fetch   # streams 14 GB (6 to 12 minutes), keeps 1.7 GB in .cache/local_counts
    python3 local_counts.py build   # about 1 minute

The world is a quadtree: 4° tiles split down to 0.5° while they hold more than 50,000
observations, so Berlin is in a cell of about 50 km and the Masai Mara in one of 100 km. Each
cell lists its species with at least 2 observations. Sizes were compared in
DataPipeline/README.md. Rebuild after a catalog rebuild: new species have no counts until then.

File (little endian): "ACNT", uint32 version, species count S, cell count C;
S × uint32 taxon ids (ascending); C × uint32 cell keys (ascending); (C + 1) × uint32 offsets into
the rest. Cell key: level << 20 | row << 10 | column; level 0 is 4° cells, 3 is 0.5°, rows from 90° S,
columns from 180° W. A cell is raw DEFLATE of: varint n; n varints, the gaps between ascending species
indices (first index, then difference - 1); n 4-bit codes, low nibble first: count = 2 · 2^(0.65 · code).
"""
import argparse, gzip, sqlite3, struct, subprocess, tempfile, urllib.request, zlib
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache/local_counts"
RESOURCES = HERE.parent / "AnimalGuide/Resources"
BUCKET = "https://inaturalist-open-data.s3.amazonaws.com/"
CHUNK = 256 << 20
SPLIT, MINIMUM, STEP, LEVELS = 50_000, 2, 0.65, 4


def fetch():
    CACHE.mkdir(parents=True, exist_ok=True)
    taxa = CACHE / "taxa.csv.gz"
    urllib.request.urlretrieve(BUCKET + "taxa.csv.gz", taxa)
    catalog = sorted(t for name in ("AnimalGuide", "PlantGuide")
                     for t, in sqlite3.connect(RESOURCES / f"{name}.sqlite").execute("SELECT id FROM taxon"))
    index = {t: i for i, t in enumerate(catalog)}
    with gzip.open(taxa, "rt") as source, open(CACHE / "map.txt", "w") as out:
        columns = next(source).rstrip("\n").split("\t")
        id_column, ancestry = columns.index("taxon_id"), columns.index("ancestry")
        for line in source:
            fields = line.rstrip("\n").split("\t")
            # Subspecies count for their species.
            chain = [fields[id_column]] + fields[ancestry].split("/")[::-1]
            species = next((index[int(t)] for t in chain if t and int(t) in index), None)
            if species is not None:
                out.write(f"{fields[id_column]} {species}\n")
    np.save(CACHE / "species.npy", np.array(catalog, np.uint32))

    tool = CACHE / "observation_cells"
    subprocess.run(["cc", "-O2", "-o", tool, HERE / "observation_cells.c"], check=True)
    url = BUCKET + "observations.csv.gz"
    with urllib.request.urlopen(urllib.request.Request(url, method="HEAD")) as head:
        total, tag = int(head.headers["Content-Length"]), head.headers["ETag"]
    unzip = subprocess.Popen(["gzip", "-dc"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    cells = subprocess.Popen([tool, CACHE / "map.txt", CACHE / "cells.bin"], stdin=unzip.stdout)
    unzip.stdout.close()
    with tempfile.TemporaryDirectory(dir=CACHE) as folder, ThreadPoolExecutor(3) as pool:
        def load(start):
            end = min(start + CHUNK, total) - 1
            part = Path(folder) / str(start)
            subprocess.run(["curl", "-sf", "--retry", "8", "--retry-all-errors", "-H", f"If-Match: {tag}",
                            "-r", f"{start}-{end}", "-o", part, url], check=True)
            assert part.stat().st_size == end - start + 1
            return part

        # Three pieces ahead: the next ones load while one is unpacked.
        starts = list(range(0, total, CHUNK))
        ahead = deque(pool.submit(load, s) for s in starts[:3])
        for n in range(len(starts)):
            part = ahead.popleft().result()
            if n + 3 < len(starts):
                ahead.append(pool.submit(load, starts[n + 3]))
            unzip.stdin.write(part.read_bytes())
            part.unlink()
            print(f"{n + 1} of {len(starts)} pieces", flush=True)
    unzip.stdin.close()
    if unzip.wait() or cells.wait():
        raise SystemExit("the download could not be read")


def varints(values):
    out = bytearray()
    for value in values:
        while value > 127:
            out.append(value & 127 | 128)
            value >>= 7
        out.append(value)
    return out


def build():
    catalog = np.load(CACHE / "species.npy").astype(np.int64)
    pairs = np.fromfile(CACHE / "cells.bin", np.uint32).reshape(-1, 2)
    keys = pairs[:, 1].astype(np.int64) << 20 | pairs[:, 0]
    del pairs
    keys, counts = np.unique(keys, return_counts=True)
    place, species = keys >> 20, keys & 0xFFFFF
    row, column = place // 1440, place % 1440

    totals = np.zeros((720, 1440), np.int64)
    np.add.at(totals, (row, column), counts)
    key_of = np.zeros((720, 1440), np.int64)
    tiles = [(0, y, x) for y in range(45) for x in range(90)]
    while tiles:
        level, y, x = tiles.pop()
        width = 16 >> level   # in 0.25° steps
        area = np.s_[y * width:(y + 1) * width, x * width:(x + 1) * width]
        if level < LEVELS - 1 and totals[area].sum() > SPLIT:
            tiles += [(level + 1, 2 * y + a, 2 * x + b) for a in (0, 1) for b in (0, 1)]
        else:
            key_of[area] = level << 20 | y << 10 | x

    merged = key_of[row, column] << 20 | species
    order = np.argsort(merged, kind="stable")
    merged, first = np.unique(merged[order], return_index=True)
    counts = np.add.reduceat(counts[order], first)
    kept = counts >= MINIMUM
    merged, counts = merged[kept], counts[kept]
    used, species = np.unique(merged & 0xFFFFF, return_inverse=True)
    codes = np.clip(np.round(np.log2(counts / 2) / STEP), 0, 15).astype(np.uint8)

    cells, starts = np.unique(merged >> 20, return_index=True)
    blobs = []
    for start, end in zip(starts, np.append(starts[1:], len(merged))):
        gaps = np.diff(species[start:end], prepend=-1) - 1
        nibbles = np.append(codes[start:end], np.zeros((end - start) % 2, np.uint8))
        packer = zlib.compressobj(9, zlib.DEFLATED, -15)
        raw = bytes(varints([int(end - start)] + gaps.tolist())) + (nibbles[::2] | nibbles[1::2] << 4).tobytes()
        blobs.append(packer.compress(raw) + packer.flush())
    out = RESOURCES / "LocalCounts.bin"
    out.write_bytes(b"ACNT" + struct.pack("<III", 1, len(used), len(cells))
                    + catalog[used].astype("<u4").tobytes() + cells.astype("<u4").tobytes()
                    + np.cumsum([0] + [len(b) for b in blobs]).astype("<u4").tobytes() + b"".join(blobs))
    print(f"{len(cells)} cells, {len(used)} species, {len(merged) / 1e6:.1f}M entries, {out.stat().st_size / 1e6:.1f} MB")


class LocalCounts:
    """Reads the file as the app does."""

    def __init__(self, path=RESOURCES / "LocalCounts.bin"):
        data = path.read_bytes()
        magic, version, species, cells = struct.unpack("<4sIII", data[:16])
        assert magic == b"ACNT" and version == 1
        self.species = np.frombuffer(data, "<u4", species, 16)
        self.cells = np.frombuffer(data, "<u4", cells, 16 + 4 * species).tolist()
        self.offsets = np.frombuffer(data, "<u4", cells + 1, 16 + 4 * (species + cells)).tolist()
        self.data = data[16 + 4 * (species + 2 * cells + 1):]
        self.index = {key: n for n, key in enumerate(self.cells)}

    def at(self, latitude, longitude):
        """{taxon id: observations} of the cell at a point, or None without one."""
        for level in range(LEVELS):
            width = 4 / 2 ** level
            row = min(int((latitude + 90) / width), int(180 / width) - 1)
            column = min(int((longitude + 180) / width), int(360 / width) - 1)
            n = self.index.get(level << 20 | row << 10 | column)
            if n is not None:
                raw = zlib.decompress(self.data[self.offsets[n]:self.offsets[n + 1]], -15)
                values, position = [], 0
                while not values or len(values) <= values[0]:
                    value = shift = 0
                    while True:
                        byte = raw[position]
                        position += 1
                        value |= (byte & 127) << shift
                        shift += 7
                        if byte < 128:
                            break
                    values.append(value)
                result, species = {}, -1
                for i, gap in enumerate(values[1:]):
                    species += gap + 1
                    code = raw[position + i // 2] >> (4 * (i % 2)) & 15
                    result[int(self.species[species])] = round(2 * 2 ** (STEP * code))
                return result
        return None


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("step", choices=("fetch", "build"))
    {"fetch": fetch, "build": build}[parser.parse_args().step]()
