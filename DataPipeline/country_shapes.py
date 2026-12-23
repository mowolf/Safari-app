#!/usr/bin/env python3
"""Country outlines for the app's offline country lookup (photo identification without a
connection): Natural Earth 1:10m, simplified to 0.02 degrees (about 2 km), in the encoding of
the range maps (`encode_range()`). Codes are the catalog's `region.iso_code`.

    python3 country_shapes.py        # .cache/ne_10m_admin_0_countries.zip -> CountryShapes.json
"""
import base64, json
from pathlib import Path

from build_database import RANGE_QUANTUM, encode_range, load_countries

HERE = Path(__file__).resolve().parent


def main():
    regions, shapes = load_countries(HERE / ".cache/ne_10m_admin_0_countries.zip", 0)
    countries = []
    for region, shape in zip(regions, shapes):
        if region["iso_code"]:
            bounds, data = encode_range(shape, max_tolerance=RANGE_QUANTUM)
            countries.append({"code": region["iso_code"], "bounds": [round(b, 4) for b in bounds],
                              "shape": base64.b64encode(data).decode()})
    out = HERE.parent / "AnimalGuide/Resources/CountryShapes.json"
    out.write_text(json.dumps({"quantum": RANGE_QUANTUM, "countries": countries}, separators=(",", ":")))
    print(f"{len(countries)} countries, {out.stat().st_size / 1e6:.2f} MB")


if __name__ == "__main__":
    main()
