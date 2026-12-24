#!/usr/bin/env bash
# Checks the App Store texts in metadata/ against App Store Connect's limits and the screenshot sizes.
set -euo pipefail
cd "$(dirname "$0")"
python3 - <<'PY'
import glob, re, shutil, subprocess, sys
import listing
sizes = {("1320", "2868"), ("2868", "1320"), ("2064", "2752"), ("2752", "2064")}
ok = True
for locale in listing.locales():
    for field, text in listing.texts(locale).items():
        good = len(text) <= listing.LIMITS[field]
        ok &= good
        print(f"{'OK' if good else 'BAD':4} {locale} {field:18} {len(text):5} / {listing.LIMITS[field]}")
if not shutil.which("sips"):
    print("Screenshot sizes not checked (needs macOS)")
for png in sorted(glob.glob("screenshots/*/*/*.png")) if shutil.which("sips") else []:
    out = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", png], capture_output=True, text=True).stdout
    size = tuple(re.findall(r"pixel\w+: (\d+)", out))
    good = size in sizes
    ok &= good
    print(f"{'OK' if good else 'BAD':4} {png:36} {'×'.join(size)}")
sys.exit(0 if ok else 1)
PY
