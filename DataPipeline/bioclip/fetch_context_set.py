#!/usr/bin/env python3
"""Evaluation photos for the place, season and time-of-day weights of photo identification:
one random research-grade iNaturalist observation per species (animals and plants, species
sampled by sqrt(observation count)). Unlike fetch_eval_set.py, which takes each species'
newest observation, the months and hours are those the species is really observed in.

    python3 fetch_context_set.py eval/context --animals 900 --plants 400
"""
import argparse, concurrent.futures, json, random, sqlite3, time
from pathlib import Path

from fetch_eval_set import get

RESOURCES = Path(__file__).resolve().parents[2] / "AnimalGuide/Resources"


def sample(kingdom, count):
    database = RESOURCES / ("AnimalGuide.sqlite" if kingdom == "animals" else "PlantGuide.sqlite")
    rows = sqlite3.connect(database).execute(
        "SELECT id, observation_count FROM taxon WHERE observation_count >= 20 ORDER BY id").fetchall()
    weights = [n ** 0.5 for _, n in rows]
    chosen = set()
    while len(chosen) < count:
        chosen.add(random.choices(rows, weights)[0][0])
    return [(kingdom, taxon) for taxon in sorted(chosen)]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("out", type=Path)
    p.add_argument("--animals", type=int, default=900)
    p.add_argument("--plants", type=int, default=400)
    p.add_argument("--seed", type=int, default=7)
    a = p.parse_args()
    random.seed(a.seed)
    a.out.mkdir(parents=True, exist_ok=True)
    path = a.out / "items.json"
    items = json.loads(path.read_text()) if path.exists() else []
    done = {i["taxon_id"] for i in items}
    chosen = sample("animals", a.animals) + sample("plants", a.plants)
    random.shuffle(chosen)
    pool = concurrent.futures.ThreadPoolExecutor(6)

    def photo(item):
        dest = a.out / f"{item['obs_id']}.jpg"
        if not dest.exists():
            dest.write_bytes(get(item["url"]))

    list(pool.map(photo, items))

    def fetch(entry):
        """A random observation with a time (three at once stay below 60 requests a minute)."""
        kingdom, taxon = entry
        data = json.loads(get("https://api.inaturalist.org/v1/observations?quality_grade=research&photos=true&geo=true"
                              f"&captive=false&per_page=5&order_by=random&taxon_id={taxon}"))
        time.sleep(2)
        for obs in data["results"]:
            details = obs.get("observed_on_details") or {}
            if not obs.get("time_observed_at") or not obs.get("geojson") or "url" not in (obs.get("photos") or [{}])[0]:
                continue
            lon, lat = obs["geojson"]["coordinates"]
            return {"taxon_id": taxon, "kingdom": kingdom, "obs_id": obs["id"], "lat": lat, "lon": lon,
                    "time": obs["time_observed_at"], "month": details.get("month"), "hour": details.get("hour"),
                    "place_ids": obs.get("place_ids", []), "url": obs["photos"][0]["url"].replace("square", "medium")}

    with concurrent.futures.ThreadPoolExecutor(3) as api:
        for n, item in enumerate(api.map(fetch, [c for c in chosen if c[1] not in done])):
            if item:
                items.append(item)
                pool.submit(photo, item)
            if n % 25 == 0:
                path.write_text(json.dumps(items))
                print(n, len(items), flush=True)
    pool.shutdown()
    path.write_text(json.dumps(items))
    print("done", len(items))


if __name__ == "__main__":
    main()
