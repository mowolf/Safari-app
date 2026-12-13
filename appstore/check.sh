#!/usr/bin/env bash
# Checks the App Store texts in metadata/ against App Store Connect's limits and the screenshot sizes.
set -euo pipefail
cd "$(dirname "$0")"
python3 - <<'PY'
import glob, os, re, subprocess, sys
limits = {"name": 30, "subtitle": 30, "promotional_text": 170, "description": 4000, "keywords": 100}
sizes = {("1320", "2868"), ("2868", "1320"), ("2064", "2752"), ("2752", "2064")}
ok = True
for path in sorted(glob.glob("metadata/*/*.txt")):
    field = os.path.splitext(os.path.basename(path))[0]
    n = len(open(path, encoding="utf-8").read().strip())
    good = n <= limits.get(field, 10**6) and n > 0
    ok &= good
    print(f"{'OK' if good else 'BAD':4} {path:36} {n:5} / {limits.get(field, '-')}")
for png in sorted(glob.glob("screenshots/*/*/*.png")):
    out = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", png], capture_output=True, text=True).stdout
    size = tuple(re.findall(r"pixel\w+: (\d+)", out))
    good = size in sizes
    ok &= good
    print(f"{'OK' if good else 'BAD':4} {png:36} {'×'.join(size)}")
sys.exit(0 if ok else 1)
PY
