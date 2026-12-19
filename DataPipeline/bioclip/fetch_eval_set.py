#!/usr/bin/env python3
"""Downloads a small evaluation set of research-grade iNaturalist photos (species, photo,
place, date) for taxa in a catalog, sampled by sqrt(observation count).

    python3 fetch_eval_set.py ../../AnimalGuide/Resources/AnimalGuide.sqlite eval/animals --taxa 300
"""
import argparse, json, random, sqlite3, time, urllib.request
from pathlib import Path

UA = {"User-Agent": "AnimalGuide-DataPipeline/1.0"}


def get(url):
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return r.read()
        except Exception as exc:
            time.sleep(5 * (attempt + 1))
    raise RuntimeError(url)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("database", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--taxa", type=int, default=300)
    p.add_argument("--seed", type=int, default=1)
    a = p.parse_args()
    rows = sqlite3.connect(a.database).execute(
        "SELECT id, observation_count FROM taxon WHERE observation_count >= 20").fetchall()
    random.seed(a.seed)
    weights = [n ** 0.5 for _, n in rows]
    chosen = set()
    while len(chosen) < a.taxa:
        chosen.add(random.choices(rows, weights)[0][0])
    chosen = sorted(chosen)
    a.out.mkdir(parents=True, exist_ok=True)
    items = []
    for start in range(0, len(chosen), 30):
        batch = chosen[start:start + 30]
        data = json.loads(get("https://api.inaturalist.org/v1/observations?quality_grade=research&photos=true"
                              f"&geo=true&per_page=200&taxon_id={','.join(map(str, batch))}"))
        time.sleep(1.5)
        seen = set()
        for obs in data["results"]:
            tid = obs["taxon"]["id"]
            if tid in seen or tid not in batch or not obs.get("photos") or not obs.get("geojson"):
                continue
            photo = obs["photos"][0]
            if "url" not in photo:
                continue
            seen.add(tid)
            lon, lat = obs["geojson"]["coordinates"]
            items.append({"taxon_id": tid, "obs_id": obs["id"], "lat": lat, "lon": lon,
                          "date": obs.get("observed_on"), "place_ids": obs.get("place_ids", []),
                          "url": photo["url"].replace("square", "medium")})
    for item in items:
        dest = a.out / f"{item['obs_id']}.jpg"
        if not dest.exists():
            dest.write_bytes(get(item["url"]))
            time.sleep(0.3)
    (a.out / "items.json").write_text(json.dumps(items, indent=1))
    print(len(items), "photos for", len({i['taxon_id'] for i in items}), "taxa")


if __name__ == "__main__":
    main()
