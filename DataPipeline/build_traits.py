#!/usr/bin/env python3
"""
Add animal traits (size, sex differences, colours, habitat, biome, activity, diet …)
to the Animal Guide database built by build_database.py.

Run it after build_database.py; it reads AnimalGuide.sqlite and AnimalRanges.sqlite and
(re)writes the `taxon_trait` table of AnimalGuide.sqlite. Sources are downloaded into
--cache-dir; see DataPipeline/README.md for the list, licences and how each field is
derived.

Usage:
  pip install -r requirements.txt
  python3 build_traits.py
  python3 build_traits.py --skip-wikipedia        # datasets and biomes only
  python3 build_traits.py --biomes-only           # only re-measure biomes (after clip_ranges.py)
"""
from __future__ import annotations

import argparse
import csv
import io
import json
import math
import multiprocessing
import os
import re
import sqlite3
import sys
import time
import urllib.parse
import urllib.request
import zipfile
import zlib
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np

from aquatic_biomes import apply_aquatic_biomes
from bird_lifestyle import apply_bird_lifestyle
from bird_plumage import apply_plumage
from land_sea import apply_land_sea
from leptraits import apply_wingspans
from supplemental_traits import apply_supplemental_traits

csv.field_size_limit(sys.maxsize)

SOURCES = {
    # name: (url, cached file name)
    "avonet": ("https://ndownloader.figshare.com/files/38429873", "AVONET_ELEData.zip"),
    "elton_birds": ("https://ndownloader.figshare.com/files/5631081", "EltonTraits_BirdFuncDat.txt"),
    "elton_mammals": ("https://ndownloader.figshare.com/files/5631084", "EltonTraits_MamFuncDat.txt"),
    "amniote": ("https://ndownloader.figshare.com/files/8067269", "Amniote_ECOL_96_269.zip"),
    "pantheria": ("https://esapubs.org/archive/ecol/E090/184/PanTHERIA_1-0_WR05_Aug2008.txt", "PanTHERIA_1-0_WR05_Aug2008.txt"),
    "amphibio": ("https://ndownloader.figshare.com/files/8828578", "AmphiBIO_v1.zip"),
    "lizards": ("https://zenodo.org/api/records/4942721/files/Data%20(revised).txt/content", "Meiri_lizard_life_history.txt"),
    "fishbase_species": ("https://huggingface.co/datasets/cboettig/fishbase/resolve/main/data/fb/v25.04/parquet/species.parquet",
                         "fishbase_v25.04_species.parquet"),
    "fishbase_ecology": ("https://huggingface.co/datasets/cboettig/fishbase/resolve/main/data/fb/v25.04/parquet/ecology.parquet",
                         "fishbase_v25.04_ecology.parquet"),
    "combine": ("https://ndownloader.figshare.com/files/27703263", "COMBINE_trait_data_reported.csv"),
    "anage": ("https://genomics.senescence.info/species/dataset.zip", "AnAge_dataset.zip"),
    "squambase": ("https://zenodo.org/records/10602503/files/Supplementary_Table_S1_-_squamBase1.xlsx?download=1",
                  "SquamBase1.xlsx"),
    "nests": ("https://zenodo.org/records/10128906/files/NestTrait_v2.csv?download=1", "NestTrait_v2.csv"),
    "cobreed": ("https://zenodo.org/records/14697198/files/Co_BreeD_V1.zip?download=1", "Co_BreeD_V1.zip"),
    "plumage": ("https://zenodo.org/api/records/5006927/files/plumage_scores.csv/content", "Dale2015_plumage_scores.csv"),
    "ecoregions": ("https://storage.googleapis.com/teow2016/Ecoregions2017.zip", "Ecoregions2017.zip"),
}

WIKIPEDIA_API = "https://en.wikipedia.org/w/api.php"
USER_AGENT = "AnimalGuideDataPipeline/1.0 (offline field guide; open-data build script)"


def log(msg: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {msg}", flush=True)


def fetch(cache: Path, key: str) -> Path:
    url, name = SOURCES[key]
    dest = cache / name
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    log(f"Downloading {url}")
    cache.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=600) as response, open(tmp, "wb") as out:
        while chunk := response.read(1 << 20):
            out.write(chunk)
    tmp.rename(dest)
    return dest


def number(value) -> float | None:
    """Parse a dataset number; NA, blanks and -999 placeholders become None."""
    if value is None:
        return None
    try:
        x = float(str(value).strip().replace(",", "."))
    except ValueError:
        return None
    if math.isnan(x) or x <= -998 or x <= 0:
        return None
    return x


# ---------------------------------------------------------------------------
# Name matching

ENDINGS = re.compile(r"(us|a|um|is|e|os|i|ae|er|ra|rum)$")


def norm(name: str) -> str:
    return " ".join(name.replace("_", " ").strip().lower().split()[:2])


def stem(name: str) -> str:
    parts = norm(name).split()
    if len(parts) < 2:
        return norm(name)
    return parts[0] + " " + ENDINGS.sub("", parts[1])


class Matcher:
    """Maps dataset species names to catalog taxon ids: exact binomial first,
    then the same genus with a different Latin gender ending (-us/-a/-um …)."""

    def __init__(self, taxa: dict[int, dict]):
        self.exact: dict[str, int] = {}
        stems: dict[str, list[int]] = defaultdict(list)
        for tid, t in taxa.items():
            self.exact.setdefault(norm(t["name"]), tid)
            stems[stem(t["name"])].append(tid)
        self.stems = {k: v[0] for k, v in stems.items() if len(v) == 1}
        self.matched: Counter = Counter()
        # External ids from build_links.py: {"fishbase": {"123": taxon_id}, ...}
        self.ids: dict[str, dict[str, int]] = defaultdict(dict)

    def __call__(self, name: str | None, source: str, ids: dict[str, object] | None = None) -> int | None:
        """The taxon for a dataset row: by an external id (e.g. {"fishbase": SpecCode}) when the
        row has one that Wikidata links to a catalog taxon, else by scientific name."""
        tid = None
        for database, value in (ids or {}).items():
            if value is not None and value == value:  # skip NaN
                key = str(int(value)) if isinstance(value, float) else str(value)
                tid = self.ids[database].get(key)
                if tid:
                    break
        if not tid and name:
            tid = self.exact.get(norm(name)) or self.stems.get(stem(name))
        if tid:
            self.matched[source] += 1
        return tid


# ---------------------------------------------------------------------------
# Trait record

LIST_FIELDS = ("habitats", "lifestyle", "activity", "diet", "colors", "patterns")


# How it lives and breeds (life history), fish depth and danger, Red List category.
LIFE_FIELDS = ("lifespan_y", "young", "broods_per_year", "gestation_d", "incubation_d", "maturity_d",
               "group_size", "home_range_km2", "birth", "depth_min_m", "depth_max_m", "danger", "iucn_status",
               "weaning_d", "hibernates", "elevation_min_m", "elevation_max_m", "openness", "nest",
               "social", "parental_care", "life_cycle", "larval_diet", "development_d", "adult_lifespan_d",
               "lifespan_typical_y")


class Traits:
    __slots__ = ("mass_g", "length_cm", "length_kind", "wingspan_cm", "male_mass_g", "female_mass_g",
                 "male_length_cm", "female_length_cm", "sex_size", "sex_looks", "migration",
                 *LIST_FIELDS, *LIFE_FIELDS, "biomes", "sources")

    def __init__(self):
        for f in self.__slots__:
            setattr(self, f, None)
        self.sources = []

    def set(self, field: str, value, source: str, override: bool = False) -> None:
        """Set a field unless an earlier (preferred) source already did."""
        if value is None or value == [] or value == "":
            return
        if getattr(self, field) is not None and not override:
            return
        setattr(self, field, value)
        if source not in self.sources:
            self.sources.append(source)


def ranked(scores: dict[str, float], minimum: float, limit: int = 4) -> list[str] | None:
    """Keys whose score is at least `minimum`, highest first."""
    keys = [k for k, v in sorted(scores.items(), key=lambda kv: -kv[1]) if v >= minimum]
    return keys[:limit] or None


# ---------------------------------------------------------------------------
# Datasets

AVONET_HABITAT = {
    "Forest": "forest", "Woodland": "woodland", "Shrubland": "shrubland", "Grassland": "grassland",
    "Desert": "desert", "Rock": "rock", "Wetland": "wetland", "Riverine": "freshwater",
    "Coastal": "coast", "Marine": "sea", "Human Modified": "urban",
}
AVONET_LIFESTYLE = {"Aerial": "air", "Terrestrial": "ground", "Insessorial": "trees", "Aquatic": "water"}
AVONET_DIET = {
    "Frugivore": "fruit", "Granivore": "seeds", "Nectarivore": "nectar", "Herbivore terrestrial": "plants",
    "Herbivore aquatic": "plants", "Invertivore": "invertebrates", "Vertivore": "vertebrates",
    "Aquatic predator": "fish", "Scavenger": "carrion", "Omnivore": "omnivore",
}
ELTON_DIET = {
    "Diet-Inv": "invertebrates", "Diet-Vend": "vertebrates", "Diet-Vect": "vertebrates",
    "Diet-Vunk": "vertebrates", "Diet-Vfish": "fish", "Diet-Scav": "carrion", "Diet-Fruit": "fruit",
    "Diet-Nect": "nectar", "Diet-Seed": "seeds", "Diet-PlantO": "plants",
}


def elton_diet(row) -> list[str] | None:
    scores: dict[str, float] = defaultdict(float)
    for column, code in ELTON_DIET.items():
        scores[code] += number(row.get(column)) or 0
    return ranked(scores, 20, 3)


def load_avonet(path: Path, match: Matcher, traits) -> None:
    import pandas as pd
    with zipfile.ZipFile(path) as z:
        sheets = [("ELEData/TraitData/AVONET2_eBird.xlsx", "AVONET2_eBird", "Species2"),
                  ("ELEData/TraitData/AVONET1_Birdlife.xlsx", "AVONET1_BirdLife", "Species1"),
                  ("ELEData/TraitData/AVONET3_BirdTree.xlsx", "AVONET3_BirdTree", "Species3")]
        for member, sheet, column in sheets:  # eBird/Clements first: closest to iNaturalist
            df = pd.read_excel(io.BytesIO(z.read(member)), sheet_name=sheet)
            for row in df.to_dict("records"):
                tid = match(row.get(column), "AVONET", {"avibase": row.get("Avibase.ID2")})
                if not tid:
                    continue
                t = traits[tid]
                t.set("mass_g", number(row.get("Mass")), "AVONET")
                density = number(row.get("Habitat.Density"))
                t.set("openness", {1: "dense", 2: "semi_open", 3: "open"}.get(int(density)) if density else None, "AVONET")
                habitat = AVONET_HABITAT.get(row.get("Habitat"))
                t.set("habitats", [habitat] if habitat else None, "AVONET")
                migration = number(row.get("Migration"))
                t.set("migration", int(migration) if migration else None, "AVONET")
                lifestyle = AVONET_LIFESTYLE.get(row.get("Primary.Lifestyle"))
                t.set("lifestyle", [lifestyle] if lifestyle else None, "AVONET")
                diet = AVONET_DIET.get(row.get("Trophic.Niche"))
                t.set("diet", [diet] if diet else None, "AVONET")


def read_tsv(data: bytes | str, delimiter="\t"):
    text = data.decode("latin-1") if isinstance(data, bytes) else data
    return csv.DictReader(io.StringIO(text.replace("\r\n", "\n").replace("\r", "\n")), delimiter=delimiter)


def load_elton_birds(path: Path, match: Matcher, traits) -> None:
    for row in read_tsv(path.read_bytes()):
        tid = match(row.get("Scientific"), "EltonTraits")
        if not tid:
            continue
        t = traits[tid]
        # Foraging strata; bird_lifestyle.py puts AVONET's primary lifestyle (where the bird is
        # seen: perched, soaring …) back in front at the end.
        strata: dict[str, float] = defaultdict(float)
        strata["water"] += (number(row.get("ForStrat-watbelowsurf")) or 0) + (number(row.get("ForStrat-wataroundsurf")) or 0)
        strata["ground"] += number(row.get("ForStrat-ground")) or 0
        for c in ("ForStrat-understory", "ForStrat-midhigh", "ForStrat-canopy"):
            strata["trees"] += number(row.get(c)) or 0
        strata["air"] += number(row.get("ForStrat-aerial")) or 0
        t.set("lifestyle", ranked(strata, 30, 3), "EltonTraits", override=True)
        t.set("diet", elton_diet(row), "EltonTraits", override=True)
        if row.get("Nocturnal") in ("0", "1"):
            t.set("activity", ["night"] if row["Nocturnal"] == "1" else ["day"], "EltonTraits")
        t.set("mass_g", number(row.get("BodyMass-Value")), "EltonTraits")


def load_elton_mammals(path: Path, match: Matcher, traits) -> None:
    strata = {"G": ["ground"], "S": ["ground", "trees"], "Ar": ["trees"], "A": ["air"], "M": ["water"]}
    for row in read_tsv(path.read_bytes()):
        tid = match(row.get("Scientific"), "EltonTraits")
        if not tid:
            continue
        t = traits[tid]
        t.set("lifestyle", strata.get(row.get("ForStrat-Value", "").strip()), "EltonTraits")
        t.set("diet", elton_diet(row), "EltonTraits")
        activity = [code for column, code in (("Activity-Diurnal", "day"), ("Activity-Crepuscular", "twilight"),
                                              ("Activity-Nocturnal", "night")) if row.get(column) == "1"]
        t.set("activity", activity, "EltonTraits")
        t.set("mass_g", number(row.get("BodyMass-Value")), "EltonTraits")


def load_combine(path: Path, match: Matcher, traits) -> None:
    """COMBINE (Soria et al. 2021, CC BY 4.0): reported (not imputed) values for mammals."""
    for row in read_tsv(path.read_bytes(), delimiter=","):
        tid = match(row.get("iucn2020_binomial"), "COMBINE")
        if not tid:
            continue
        t = traits[tid]
        n = lambda c: number(row.get(c))  # noqa: E731
        longevity = n("max_longevity_d")
        t.set("lifespan_y", longevity and round(longevity / 365.25, 1), "COMBINE")
        t.set("young", n("litter_size_n"), "COMBINE")
        t.set("broods_per_year", n("litters_per_year_n"), "COMBINE")
        t.set("gestation_d", n("gestation_length_d"), "COMBINE")
        t.set("maturity_d", n("female_maturity_d") or n("maturity_d"), "COMBINE")
        t.set("weaning_d", n("weaning_age_d"), "COMBINE")
        t.set("group_size", n("social_group_n"), "COMBINE")
        t.set("home_range_km2", n("home_range_km2"), "COMBINE")
        if row.get("hibernation_torpor") in ("0", "1"):
            t.set("hibernates", int(row["hibernation_torpor"]), "COMBINE")
        upper = n("upper_elevation_m")
        if upper:
            lower = row.get("lower_elevation_m")
            t.set("elevation_max_m", upper, "COMBINE")
            t.set("elevation_min_m", float(lower) if lower not in (None, "", "NA") else 0.0, "COMBINE")


def load_anage(path: Path, match: Matcher, traits) -> None:
    """AnAge (HAGR, CC BY 3.0): longevity and life history of about 4,600 animals."""
    with zipfile.ZipFile(path) as z:
        for row in read_tsv(z.read("anage_data.txt")):
            if row.get("Kingdom") != "Animalia":
                continue
            tid = match(f"{row.get('Genus')} {row.get('Species')}", "AnAge")
            if not tid:
                continue
            t = traits[tid]
            n = lambda c: number(row.get(c))  # noqa: E731
            if row.get("Data quality") not in ("low", "questionable"):
                t.set("lifespan_y", n("Maximum longevity (yrs)"), "AnAge")
            t.set("maturity_d", n("Female maturity (days)") or n("Male maturity (days)"), "AnAge")
            days = n("Gestation/Incubation (days)")
            t.set("gestation_d" if row.get("Class") == "Mammalia" else "incubation_d", days, "AnAge")
            t.set("weaning_d", n("Weaning (days)"), "AnAge")
            t.set("young", n("Litter/Clutch size"), "AnAge")
            t.set("broods_per_year", n("Litters/Clutches per year"), "AnAge")


def load_pantheria(path: Path, match: Matcher, traits) -> None:
    for row in read_tsv(path.read_bytes()):
        tid = match(row.get("MSW05_Binomial"), "PanTHERIA")
        if not tid:
            continue
        t = traits[tid]
        t.set("mass_g", number(row.get("5-1_AdultBodyMass_g")), "PanTHERIA")
        length = number(row.get("13-1_AdultHeadBodyLen_mm"))
        if length and t.length_cm is None:
            t.set("length_cm", round(length / 10, 1), "PanTHERIA")
            t.length_kind = "body"
        cycle = number(row.get("1-1_ActivityCycle"))
        t.set("activity", {1: ["night"], 2: ["twilight"], 3: ["day"]}.get(int(cycle)) if cycle else None, "PanTHERIA")
        longevity = number(row.get("17-1_MaxLongevity_m"))
        t.set("lifespan_y", longevity and round(longevity / 12, 1), "PanTHERIA")
        t.set("young", number(row.get("15-1_LitterSize")), "PanTHERIA")
        t.set("broods_per_year", number(row.get("16-1_LittersPerYear")), "PanTHERIA")
        t.set("gestation_d", number(row.get("9-1_GestationLen_d")), "PanTHERIA")
        t.set("maturity_d", number(row.get("23-1_SexualMaturityAge_d")), "PanTHERIA")
        t.set("group_size", number(row.get("10-2_SocialGrpSize")), "PanTHERIA")
        t.set("home_range_km2", number(row.get("22-2_HomeRange_Indiv_km2")) or number(row.get("22-1_HomeRange_km2")),
              "PanTHERIA")


def load_amniote(path: Path, match: Matcher, traits) -> None:
    with zipfile.ZipFile(path) as z:
        rows = read_tsv(z.read("Data_Files/Amniote_Database_Aug_2015.csv"), delimiter=",")
        for row in rows:
            tid = match(f"{row['genus']} {row['species']}", "Amniote")
            if not tid:
                continue
            t = traits[tid]
            t.set("mass_g", number(row.get("adult_body_mass_g")), "Amniote")
            t.set("male_mass_g", number(row.get("male_body_mass_g")), "Amniote")
            t.set("female_mass_g", number(row.get("female_body_mass_g")), "Amniote")
            t.set("male_length_cm", number(row.get("male_svl_cm")), "Amniote")
            t.set("female_length_cm", number(row.get("female_svl_cm")), "Amniote")
            t.set("lifespan_y", number(row.get("maximum_longevity_y")), "Amniote")
            t.set("young", number(row.get("litter_or_clutch_size_n")), "Amniote")
            t.set("broods_per_year", number(row.get("litters_or_clutches_per_y")), "Amniote")
            if row["class"] == "Mammalia":
                t.set("gestation_d", number(row.get("gestation_d")), "Amniote")
            else:
                t.set("incubation_d", number(row.get("incubation_d")), "Amniote")
            t.set("maturity_d", number(row.get("female_maturity_d")) or number(row.get("male_maturity_d"))
                  or number(row.get("no_sex_maturity_d")), "Amniote")
            svl = number(row.get("adult_svl_cm"))
            if svl and t.length_cm is None and row["class"] != "Aves":
                t.set("length_cm", svl, "Amniote")
                t.length_kind = "body" if row["class"] == "Mammalia" else "svl"


def load_amphibio(path: Path, match: Matcher, traits) -> None:
    with zipfile.ZipFile(path) as z:
        for row in read_tsv(z.read("AmphiBIO_v1.csv"), delimiter=","):
            tid = match(row.get("Species"), "AmphiBIO")
            if not tid:
                continue
            t = traits[tid]
            flag = lambda c: row.get(c) == "1"  # noqa: E731
            lifestyle = [code for c, code in (("Ter", "ground"), ("Arb", "trees"), ("Aqu", "water"),
                                              ("Fos", "underground")) if flag(c)]
            t.set("lifestyle", lifestyle, "AmphiBIO")
            if flag("Aqu"):
                t.set("habitats", ["freshwater"], "AmphiBIO")
            t.set("activity", [code for c, code in (("Diu", "day"), ("Crepu", "twilight"), ("Noc", "night"))
                               if flag(c)], "AmphiBIO")
            diet = [code for c, code in (("Arthro", "invertebrates"), ("Vert", "vertebrates"), ("Leaves", "plants"),
                                         ("Flowers", "plants"), ("Seeds", "seeds"), ("Fruits", "fruit")) if flag(c)]
            t.set("diet", list(dict.fromkeys(diet)), "AmphiBIO")
            t.set("mass_g", number(row.get("Body_mass_g")), "AmphiBIO")
            t.set("lifespan_y", number(row.get("Longevity_max_y")), "AmphiBIO")
            t.set("young", mean(number(row.get("Litter_size_min_n")), number(row.get("Litter_size_max_n"))), "AmphiBIO")
            maturity = mean(number(row.get("Age_at_maturity_min_y")), number(row.get("Age_at_maturity_max_y")))
            t.set("maturity_d", maturity and round(maturity * 365), "AmphiBIO")
            t.set("birth", "live" if flag("Viv") else "larvae" if flag("Lar") else "eggs" if flag("Dir") else None,
                  "AmphiBIO")
            size = number(row.get("Body_size_mm"))
            if size and t.length_cm is None:
                t.set("length_cm", round(size / 10, 1), "AmphiBIO")
                t.length_kind = "total" if row.get("Order") in ("Caudata", "Gymnophiona") else "svl"


def load_lizards(path: Path, match: Matcher, traits) -> None:
    habitat = {"saxicolous": ["rock"], "arboreal": ["trees"], "terrestrial": ["ground"], "fossorial": ["underground"],
               "semi-aquatic": ["water"], "semiaquatic": ["water"], "semi-arboreal": ["ground", "trees"]}
    votes: dict[int, Counter] = defaultdict(Counter)
    for row in read_tsv(path.read_bytes()):
        tid = match(row.get("Species"), "Meiri lizards")
        if not tid:
            continue
        # Populations of a species: the first one with a value wins.
        t = traits[tid]
        mode = (row.get("Mode of reproduction") or "").strip().lower()
        t.set("birth", {"oviparous": "eggs", "viviparous": "live"}.get(mode), "Meiri lizards")
        t.set("young", number(row.get("Mean Clutch Size")), "Meiri lizards")
        t.set("broods_per_year", number(row.get("Clutches per year")), "Meiri lizards")
        value = (row.get("Prefered Habitat Type") or "").strip().lower()
        if value in habitat:
            votes[tid][value] += 1
    for tid, counter in votes.items():
        traits[tid].set("lifestyle", habitat[counter.most_common(1)[0][0]], "Meiri lizards")


SQUAMBASE_SUBSTRATE = {"terrestrial": "ground", "arboreal": "trees", "saxicolous": "ground", "fossorial": "underground",
                       "semi-aquatic": "water", "aquatic": "water"}
SQUAMBASE_ACTIVITY = {"diurnal": ["day"], "nocturnal": ["night"], "cathemeral": ["day", "night"],
                      "crepuscular": ["twilight"]}


def load_squambase(path: Path, match: Matcher, traits) -> None:
    """SquamBase 1.0 (Meiri 2024, CC0): all 11,744 lizards and snakes."""
    import openpyxl
    sheet = openpyxl.load_workbook(path, read_only=True).worksheets[0]
    rows = sheet.iter_rows(values_only=True)
    header = next(rows)
    for values in rows:
        row = dict(zip(header, values))
        tid = match(row.get("Species name (Binomial)"), "SquamBase")
        if not tid:
            continue
        t = traits[tid]
        n = lambda c: number(row.get(c))  # noqa: E731
        text = lambda c: str(row.get(c) or "").strip().lstrip("*").lower()  # noqa: E731  (* = imputed)
        total, svl = n("maximum total length (mm)"), n("maximum SVL (mm)")
        if t.length_cm is None and (total or svl):
            t.set("length_cm", round((total or svl) / 10, 1), "SquamBase")
            t.length_kind = "total" if total else "svl"
        t.set("mass_g", n("mean female mass (g)"), "SquamBase")
        substrate = text("substrate").replace(" (imputed)", "")
        lifestyle = [SQUAMBASE_SUBSTRATE[part] for part in substrate.split("&") if part in SQUAMBASE_SUBSTRATE]
        t.set("lifestyle", list(dict.fromkeys(lifestyle)), "SquamBase")
        if "saxicolous" in substrate:
            t.set("habitats", ["rock"], "SquamBase")
        t.set("activity", SQUAMBASE_ACTIVITY.get(text("Activity time")), "SquamBase")
        # "Carnivorous" covers insects to mammals, so only plant eaters are told apart.
        t.set("diet", {"herbivorous": ["plants"], "omnivorous": ["omnivore"]}.get(text("Diet")), "SquamBase")
        t.set("birth", {"oviparous": "eggs", "viviparous": "live"}.get(text("Mode of reproduction")), "SquamBase")
        t.set("lifespan_y", n("Maximum Longevity (years)"), "SquamBase")
        maturity = mean(n("youngest age at first breeding (female, months)"),
                        n("oldest age at first breeding (female, months)"))
        t.set("maturity_d", maturity and round(maturity * 30.44), "SquamBase")
        t.set("young", mean(n("minimum mean brood size"), n("maximum mean brood size")), "SquamBase")
        t.set("broods_per_year", mean(n("Yearly broods (minimum)"), n("Yearly broods (maximum)")), "SquamBase")
        home = mean(n("Average home range size (minimum; m^2)"), n("Average home range size (maximum; m^2)"))
        t.set("home_range_km2", home and home / 1e6, "SquamBase")
        high = n("Maximum elevation (m)")
        if high:
            low = row.get("Minimum elevation (m)")
            t.set("elevation_max_m", high, "SquamBase")
            t.set("elevation_min_m", float(low) if isinstance(low, (int, float)) and low >= 0 else 0.0, "SquamBase")


# Bird nest database (Chia et al. 2023): column → code. Where the nest is, then what it is.
NEST_SITES = {"NestSite_ground": "ground", "NestSite_tree": "trees", "NestSite_nontree": "shrubs",
              "NestSite_cliff_bank": "cliffs", "NestSite_underground": "burrow", "NestSite_waterbody": "water",
              "NestSite_termite_ant": "termite"}
NEST_STRUCTURES = {"NestStr_scrape": "scrape", "NestStr_platform": "platform", "NestStr_cup": "cup",
                   "NestStr_dome": "dome", "NestStr_dome_tunnel": "tunnel", "NestStr_primary_cavity": "excavated",
                   "NestStr_second_cavity": "cavity", "NestAtt_pensile": "hanging"}


def load_nests(path: Path, match: Matcher, traits) -> None:
    """Global bird nest traits (Chia et al. 2023, CC BY 4.0): nest site and type of 9,248 birds.
    Stored as `nest`: "parasite" (lays in other birds' nests), "mound", or nest types then sites."""
    with open(path, encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            tid = match(row.get("Scientific_name"), "Bird nests", {"avibase": row.get("AvibaseID")})
            if not tid:
                continue
            if row.get("Parasite") == "1":
                nest = ["parasite"]
            elif row.get("Mound") == "1":
                nest = ["mound"]
            else:
                nest = [code for column, code in NEST_STRUCTURES.items() if row.get(column) == "1"]
                nest += [code for column, code in NEST_SITES.items() if row.get(column) == "1"]
            traits[tid].set("nest", nest or None, "Bird nests")


def load_cobreed(path: Path, match: Matcher, traits) -> None:
    """Co-BreeD (Ben Mocha et al. 2025, CC BY 4.0): which birds and mammals breed cooperatively."""
    import tempfile
    import pyreadr
    with zipfile.ZipFile(path) as z, tempfile.TemporaryDirectory() as tmp:
        rdata = z.extract("Co_BreeD_V1/Co_BreeD_V1.RData", tmp)
        table = pyreadr.read_r(rdata)["Biological_Estimates"]
    for name, verdict in table[table.culture_SMD == "NOT_APPLICABLE"].groupby(
            "sp_scientific_name_SMD").binary_cooperative_breeding_SMD.first().items():
        tid = match(name.replace("_", " "), "Co-BreeD")
        if tid and verdict == "yes":
            traits[tid].set("parental_care", "cooperative", "Co-BreeD")


def range_mid(value) -> float | None:
    return round((value[0] + value[1]) / 2, 2) if isinstance(value, list) and len(value) == 2 else None


def range_max(value) -> float | None:
    return value[1] if isinstance(value, list) and len(value) == 2 else None


def normalize_facts(f: dict, group: str) -> dict:
    """Evens out choices readers made differently (see WIKIPEDIA_FACTS.md)."""
    f = dict(f)
    if f.get("birth") in ("eggs", "larvae"):
        f.pop("gestation_d", None)
    if group == "Insecta" and f.get("life_cycle") in ("complete", "incomplete"):
        f["birth"] = "larvae" if f["life_cycle"] == "complete" else "eggs"
    if group in ("Insecta", "Arachnida") and f.get("danger"):
        # "Poisonous" there means distasteful to predators, not a risk to people.
        f["danger"] = [d for d in f["danger"] if d != "poisonous"] or None
    return f


def load_wikipedia_facts(path: Path, taxa: dict, traits, notes: list) -> None:
    """Facts an AI reader took from English Wikipedia articles (wikipedia_facts/, see
    WIKIPEDIA_FACTS.md). Datasets loaded before win; these fill the gaps."""
    if not path.exists():
        return
    source = "Wikipedia facts"
    count = 0
    lines = [line for shard in sorted(path.glob("facts_*.jsonl")) for line in shard.read_text().splitlines()
             if line.strip()]
    for line in lines:
        record = json.loads(line)
        tid, f = record["taxon_id"], record.get("facts") or {}
        if tid not in taxa or record.get("skip"):
            continue
        count += 1
        t = traits[tid]
        f = normalize_facts(f, taxa[tid]["group"])
        if f.get("length_cm") and t.length_cm is None:
            t.set("length_cm", range_max(f["length_cm"]), source)
            t.length_kind = "total"
        t.set("wingspan_cm", range_max(f.get("wingspan_cm")), source)
        t.set("mass_g", range_mid(f.get("mass_g")), source)
        for field in ("sex_size", "sex_looks", "colors", "patterns", "habitats", "lifestyle", "activity", "diet",
                      "larval_diet", "social", "life_cycle", "birth", "parental_care"):
            t.set(field, f.get(field), source)
        t.set("migration", {"sedentary": 1, "partial": 2, "migratory": 3}.get(f.get("migration")), source)
        t.set("hibernates", 1 if f.get("hibernates") else None, source)
        t.set("danger", (f.get("danger") or [None])[0], source)
        for field in ("group_size", "young", "broods_per_year", "incubation_d", "gestation_d", "development_d",
                      "maturity_d", "adult_lifespan_d", "lifespan_typical_y"):
            t.set(field, range_mid(f.get(field)), source)
        t.set("lifespan_y", f.get("lifespan_max_y"), source)
        for language, items in (record.get("notes") or {}).items():
            for position, item in enumerate(items):
                notes.append((tid, language, position, item["kind"], item["text"]))
    log(f"  Wikipedia facts: {count} animals")


FISH_FEEDING = {
    "hunting macrofauna (predator)": "fish", "selective plankton feeding": "plankton",
    "filtering plankton": "plankton", "grazing on aquatic plants": "plants", "browsing on substrate": "invertebrates",
    "picking parasites off a host (cleaner)": "invertebrates", "variable": "omnivore",
}


FISH_DANGER = {
    "venomous": "venomous", "traumatogenic": "bites", "poisonous to eat": "poisonous",
    "reports of ciguatera poisoning": "poisonous",
}


def mean(low: float | None, high: float | None) -> float | None:
    values = [v for v in (low, high) if v]
    return round(sum(values) / len(values), 1) if values else None


def load_links(path: Path, match: Matcher, traits) -> None:
    """External ids and Red List categories from build_links.py (taxon_links.csv.gz)."""
    if not path.exists():
        log(f"  no {path.name}: run build_links.py for id matching and Red List categories")
        return
    import gzip
    with gzip.open(path, "rt", encoding="utf-8") as f:
        for row in csv.DictReader(f):
            tid = int(row["taxon_id"])
            for database in ("gbif", "ncbi", "itis", "iucn", "fishbase", "eol", "avibase"):
                if row.get(database):
                    match.ids[database].setdefault(row[database], tid)
            if row.get("iucn_status"):
                traits[tid].set("iucn_status", row["iucn_status"], "IUCN via Wikidata")


def load_fishbase(species: Path, ecology: Path, match: Matcher, traits) -> None:
    import pandas as pd
    eco = pd.read_parquet(ecology).drop_duplicates("SpecCode").set_index("SpecCode")
    for row in pd.read_parquet(species).to_dict("records"):
        tid = match(f"{row['Genus']} {row['Species']}", "FishBase", {"fishbase": row["SpecCode"]})
        if not tid:
            continue
        t = traits[tid]
        t.set("lifespan_y", number(row.get("LongevityWild")), "FishBase")
        shallow = row.get("DepthRangeShallow")
        deep = number(row.get("DepthRangeDeep"))
        if deep:
            t.set("depth_max_m", deep, "FishBase")
            t.set("depth_min_m", float(shallow) if shallow is not None and shallow == shallow and shallow >= 0 else 0.0,
                  "FishBase")
        t.set("danger", FISH_DANGER.get(str(row.get("Dangerous") or "").strip().lower()), "FishBase")
        length = number(row.get("Length"))
        if length:
            t.set("length_cm", length, "FishBase")
            t.length_kind = {"TL": "total", "SL": "standard", "FL": "fork"}.get(row.get("LTypeMaxM"), "total")
        t.set("mass_g", number(row.get("Weight")), "FishBase")
        female = number(row.get("LengthFemale"))
        if female and length:
            t.set("female_length_cm", female, "FishBase")
            t.set("male_length_cm", length, "FishBase")
        habitats = []
        if row.get("Fresh") == 1 or row.get("Fresh") == -1:
            habitats.append("freshwater")
        if row.get("Brack") in (1, -1):
            habitats.append("coast")
        if row.get("Saltwater") in (1, -1):
            habitats.append("sea")
        zone = (row.get("DemersPelag") or "").lower()
        if zone == "reef-associated":
            habitats.append("reef")
        e = eco.loc[row["SpecCode"]] if row["SpecCode"] in eco.index else None
        if e is not None:
            for column, code in (("CoralReefs", "reef"), ("Mangroves", "coast"), ("Estuaries", "coast"),
                                 ("Stream", "freshwater"), ("Lakes", "freshwater")):
                if e.get(column) in (1, -1):
                    habitats.append(code)
            diet = FISH_FEEDING.get(str(e.get("FeedingType") or "").strip().lower())
            t.set("diet", [diet] if diet else None, "FishBase")
        t.set("habitats", list(dict.fromkeys(habitats)), "FishBase")
        t.set("lifestyle", ["water"], "FishBase")


def load_plumage(path: Path, match: Matcher, traits, threshold: float) -> None:
    for row in csv.DictReader(io.StringIO(path.read_text(encoding="utf-8", errors="replace"))):
        tid = match(row.get("Scientific_name"), "Dale plumage")
        male, female = number(row.get("Male_plumage_score")), number(row.get("Female_plumage_score"))
        if tid and male and female:
            traits[tid].set("sex_looks", "different" if abs(male - female) >= threshold else "similar",
                            "Dale plumage")


def derive_sex_size(t: Traits, ratio: float) -> None:
    for male, female in ((t.male_mass_g, t.female_mass_g), (t.male_length_cm, t.female_length_cm)):
        if male and female and t.sex_size is None:
            r = male / female
            if r >= ratio:
                t.sex_size = "male_larger"
            elif r <= 1 / ratio:
                t.sex_size = "female_larger"
            else:
                t.sex_size = "similar"


# ---------------------------------------------------------------------------
# Biomes from range maps × RESOLVE Ecoregions 2017

BIOMES = {
    1: "tropical_forest", 2: "dry_forest", 3: "dry_forest", 4: "temperate_forest", 5: "conifer_forest",
    6: "taiga", 7: "savanna", 8: "temperate_grassland", 9: "flooded_grassland", 10: "montane_grassland",
    11: "tundra", 12: "mediterranean", 13: "desert", 14: "mangroves",
}
GRID = 0.1  # degrees per biome raster cell (~11 km)


def build_biome_raster(shapefile: Path, cache: Path) -> np.ndarray:
    out = cache / f"biome_raster_{GRID}.npy"
    if out.exists():
        return np.load(out)
    import pyogrio
    log("Rasterizing RESOLVE Ecoregions 2017 biomes")
    df = pyogrio.read_dataframe(f"/vsizip/{shapefile}/Ecoregions2017.shp", columns=["BIOME_NUM", "ECO_NAME"])
    codes = df["BIOME_NUM"].fillna(0).astype(int).to_numpy().copy()
    codes[(df["ECO_NAME"] == "Rock and Ice").to_numpy()] = 15
    from rasterio import features, transform
    nx, ny = int(360 / GRID), int(180 / GRID)
    # Ecoregions do not overlap, so drawing order does not matter.
    shapes = ((geom, int(code)) for geom, code in zip(df.geometry.to_numpy(), codes) if geom is not None)
    raster = features.rasterize(shapes, out_shape=(ny, nx), fill=0, dtype="uint8",
                                transform=transform.from_origin(-180, 90, GRID, GRID))
    np.save(out, raster)
    return raster


def _varints(data: bytes):
    """Zigzag varints (build_database._varint zigzags every value, counts included)."""
    value = shift = 0
    for byte in data:
        value |= (byte & 0x7F) << shift
        if byte & 0x80:
            shift += 7
        else:
            yield (value >> 1) ^ -(value & 1)
            value = shift = 0


def decode_range(blob: bytes, quantum: float):
    """Inverse of build_database.encode_range: list of polygons, each a list of rings."""
    raw = zlib.decompress(blob, -15)
    it = _varints(raw)
    px = py = 0
    polygons = []
    for _ in range(next(it)):
        rings = []
        for _ in range(next(it)):
            coords = []
            for _ in range(next(it)):
                px += next(it)
                py += next(it)
                coords.append((px * quantum, py * quantum))
            rings.append(coords)
        polygons.append(rings)
    return polygons


_RASTER = None


def _biome_shares(args):
    import shapely
    tid, blob, quantum, on_land = args
    raster = _RASTER
    polys = []
    for rings in decode_range(blob, quantum):
        if len(rings[0]) >= 3:
            polys.append(shapely.Polygon(rings[0], [r for r in rings[1:] if len(r) >= 3]))
    if not polys:
        return tid, None
    geom = shapely.make_valid(shapely.MultiPolygon(polys) if len(polys) > 1 else polys[0])
    minx, miny, maxx, maxy = geom.bounds
    i0, i1 = max(0, int((minx + 180) / GRID)), min(raster.shape[1], int((maxx + 180) / GRID) + 1)
    j0, j1 = max(0, int((90 - maxy) / GRID)), min(raster.shape[0], int((90 - miny) / GRID) + 1)
    # Sample big ranges on a coarser lattice: shares need hundreds of cells, not millions.
    step = max(1, int(math.sqrt((i1 - i0) * (j1 - j0) / 40000)))
    ii = np.arange(i0, i1, step)
    jj = np.arange(j0, j1, step)
    xs = -180 + GRID * (ii + 0.5)
    ys = 90 - GRID * (jj + 0.5)
    gx, gy = np.meshgrid(xs, ys)
    shapely.prepare(geom)
    inside = shapely.contains_xy(geom, gx.ravel(), gy.ravel())
    if not inside.any():
        point = shapely.point_on_surface(geom)
        i = min(raster.shape[1] - 1, max(0, int((point.x + 180) / GRID)))
        j = min(raster.shape[0] - 1, max(0, int((90 - point.y) / GRID)))
        codes, weights = np.array([raster[j, i]]), np.array([1.0])
    else:
        gj, gi = np.meshgrid(jj, ii, indexing="ij")
        codes = raster[gj.ravel()[inside], gi.ravel()[inside]]
        weights = np.cos(np.radians(gy.ravel()[inside]))
    totals: dict[str, float] = defaultdict(float)
    for code, w in zip(codes.tolist(), weights.tolist()):
        totals[BIOMES.get(code, "ice" if code == 15 else "sea")] += w
    whole = sum(totals.values())
    # Range cells along coasts reach into the sea; that only counts for marine ranges. Ranges
    # clipped to land by clip_ranges.py only have the coastal strip at sea (on small islands
    # that can be most of the range).
    if (on_land or totals.get("sea", 0) < 0.5 * whole) and whole > totals.get("sea", 0):
        whole -= totals.pop("sea", 0)
    shares = {k: round(100 * v / whole) for k, v in totals.items()}
    return tid, {k: v for k, v in sorted(shares.items(), key=lambda kv: -kv[1]) if v >= 3}


def compute_biomes(ranges_db: Path, raster: np.ndarray, taxa: set[int], jobs: int,
                   catalog: sqlite3.Connection | None = None) -> dict[int, dict[str, int]]:
    global _RASTER
    _RASTER = raster
    con = sqlite3.connect(ranges_db)
    meta = dict(con.execute("SELECT key, value FROM meta"))
    quantum = float(meta.get("quantum", 0.02))
    on_land: set[int] = set()
    if catalog is not None and "clipped_to_land_km" in meta:
        from clip_ranges import land_taxa  # imports this module
        on_land = land_taxa("animals", catalog)[0]
    rows = [(tid, blob, quantum, tid in on_land) for tid, blob in con.execute("SELECT taxon_id, shape FROM taxon_range")
            if tid in taxa]
    log(f"Measuring biomes of {len(rows)} ranges")
    result = {}
    with multiprocessing.get_context("fork").Pool(jobs) as pool:
        for n, (tid, shares) in enumerate(pool.imap_unordered(_biome_shares, rows, chunksize=64), 1):
            if shares:
                result[tid] = shares
            if n % 20000 == 0:
                log(f"  {n}/{len(rows)}")
    return result


# ---------------------------------------------------------------------------
# Wikipedia descriptions: colours, patterns, sex differences, length

COLOR_WORDS = {
    "black": "black", "blackish": "black", "jet-black": "black", "sooty": "black",
    "white": "white", "whitish": "white", "cream": "white", "creamy": "white", "off-white": "white",
    "grey": "grey", "gray": "grey", "greyish": "grey", "grayish": "grey", "slate": "grey", "ashy": "grey",
    "silver": "grey", "silvery": "grey", "grey-brown": "grey",
    "brown": "brown", "brownish": "brown", "chestnut": "brown", "tawny": "brown", "tan": "brown", "buff": "brown",
    "buffy": "brown", "fawn": "brown", "cinnamon": "brown", "chocolate": "brown", "sandy": "brown",
    "beige": "brown", "russet": "brown", "ochre": "brown", "dun": "brown", "bronze": "brown",
    "rufous": "orange", "rusty": "orange", "orange": "orange", "orangish": "orange", "ginger": "orange",
    "red": "red", "reddish": "red", "crimson": "red", "scarlet": "red", "vermilion": "red", "carmine": "red",
    "maroon": "red", "ruby": "red",
    "yellow": "yellow", "yellowish": "yellow", "golden": "yellow", "gold": "yellow", "lemon": "yellow",
    "green": "green", "greenish": "green", "olive": "green", "emerald": "green",
    "blue": "blue", "bluish": "blue", "blueish": "blue", "azure": "blue", "turquoise": "blue", "cobalt": "blue",
    "ultramarine": "blue", "blue-grey": "blue",
    "purple": "purple", "purplish": "purple", "violet": "purple", "lilac": "purple", "mauve": "purple",
    "pink": "pink", "pinkish": "pink", "rosy": "pink",
}
PATTERN_WORDS = {
    "spot": "spots", "spots": "spots", "spotted": "spots", "speckled": "spots", "speckles": "spots",
    "dotted": "spots", "dots": "spots", "rosettes": "spots",
    "stripe": "stripes", "stripes": "stripes", "striped": "stripes", "streaked": "stripes", "streaks": "stripes",
    "streaking": "stripes",
    "band": "bands", "bands": "bands", "banded": "bands", "barred": "bands", "barring": "bands",
    "ringed": "bands", "rings": "bands",
    "mottled": "mottled", "mottling": "mottled", "blotched": "mottled", "blotches": "mottled",
    "marbled": "mottled", "dappled": "mottled", "patchy": "mottled",
    "iridescent": "iridescent", "iridescence": "iridescent", "metallic": "iridescent",
}
MINOR_PARTS = re.compile(r"^(eyes?|iris|irises|eye-ring|eyering|bill|beak|legs?|feet|foot|claws?|tongue|eggs?|"
                         r"tips?|tipped|spots?|edges?|edged|margins?|lines?|ring|nails?|teeth|mouth|pupils?)$")
DESCRIPTION_HEADINGS = re.compile(r"descri|appearance|character|morpholog|identific|physical|plumage|anatomy|"
                                  r"colou?ration|pelage", re.I)
LENGTH_RE = re.compile(r"(\d+(?:\.\d+)?)(?:\s*(?:–|-|to|and)\s*(\d+(?:\.\d+)?))?\s*(mm|cm|m)\b(?!\w)")


def strip_templates(text: str) -> str:
    out, depth, i = [], 0, 0
    while i < len(text):
        if text.startswith("{{", i):
            depth += 1
            i += 2
        elif text.startswith("}}", i) and depth:
            depth -= 1
            i += 2
        else:
            if depth == 0:
                out.append(text[i])
            i += 1
    return "".join(out)


def convert_templates(text: str) -> str:
    """{{convert|25|-|30|cm|in}} → 25–30 cm (before other templates are dropped)."""
    def repl(m):
        parts = [p.strip() for p in m.group(1).split("|")]
        if len(parts) >= 4 and parts[1] in ("-", "–", "to", "and", "or"):
            return f"{parts[0]}–{parts[2]} {parts[3]}"
        if len(parts) >= 2:
            return f"{parts[0]} {parts[1]}"
        return ""
    return re.sub(r"\{\{\s*(?:convert|cvt)\s*\|([^{}]*)\}\}", repl, text, flags=re.I)


def plain_text(wikitext: str, keep_links: bool) -> str:
    text = re.sub(r"<!--.*?-->", "", wikitext, flags=re.S)
    text = re.sub(r"<ref[^>]*/>", "", text)
    text = re.sub(r"<ref[^>]*>.*?</ref>", "", text, flags=re.S)
    text = convert_templates(text)
    text = strip_templates(text)
    text = re.sub(r"\[\[(?:File|Image):[^\[\]]*(?:\[\[[^\]]*\]\][^\[\]]*)*\]\]", "", text, flags=re.I)
    if keep_links:
        text = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]", r"\1", text)
    else:  # links usually name other animals or places: "[[black kite]]"
        text = re.sub(r"\[\[[^\]]*\]\]", " ", text)
    text = re.sub(r"<[^>]+>", " ", text)
    text = re.sub(r"'{2,}", "", text)
    return text


def description_wikitext(wikitext: str) -> str:
    """The description-like sections (with their subsections), else the lead."""
    lines = wikitext.split("\n")
    chunks, keep_level = [], None
    lead = []
    seen_heading = False
    for line in lines:
        m = re.match(r"^(=+)\s*(.*?)\s*\1\s*$", line)
        if m:
            seen_heading = True
            level = len(m.group(1))
            if keep_level is not None and level <= keep_level:
                keep_level = None
            if keep_level is None and DESCRIPTION_HEADINGS.search(m.group(2)):
                keep_level = level
            continue
        if keep_level is not None:
            chunks.append(line)
        elif not seen_heading:
            lead.append(line)
    return "\n".join(chunks) if chunks else "\n".join(lead)


def is_species_article(wikitext: str, name: str) -> bool:
    genus, _, epithet = name.partition(" ")
    head = wikitext[:6000]
    if re.search(r"\{\{\s*speciesbox", head, re.I):
        return bool(re.search(rf"\|\s*species\s*=\s*{re.escape(epithet)}\b", head)) or name in head
    if re.search(r"\{\{\s*(?:automatic taxobox|taxobox)", head, re.I):
        return bool(re.search(rf"(?:binomial|taxon)\s*=\s*''?\[?\[?{re.escape(genus)}\s+{re.escape(epithet)}\b", head))
    return False


def analyse_description(wikitext: str) -> dict:
    section = description_wikitext(wikitext)
    unlinked = plain_text(section, keep_links=False)
    linked = plain_text(section, keep_links=True)
    result: dict = {}

    colors: dict[str, float] = defaultdict(float)
    patterns: Counter = Counter()
    tokens = re.findall(r"[A-Za-z]+(?:-[A-Za-z]+)*", unlinked)
    for k, token in enumerate(tokens):
        nxt = tokens[k + 1].lower() if k + 1 < len(tokens) else ""
        if not token.islower():
            continue  # "Red List", "Black Sea", "Grey Heron"
        if token in PATTERN_WORDS:
            patterns[PATTERN_WORDS[token]] += 1
        parts = token.split("-")
        hits = [COLOR_WORDS[p] for p in parts if p in COLOR_WORDS]
        if token in COLOR_WORDS:
            hits = [COLOR_WORDS[token]]
        if not hits:
            continue
        minor = bool(MINOR_PARTS.match(nxt)) or (len(parts) > 1 and bool(MINOR_PARTS.match(parts[-1])))
        weight = 0.3 if minor else 1.0
        for n, colour in enumerate(hits):  # "reddish-brown": mostly brown
            colors[colour] += weight * (1.0 if n == len(hits) - 1 else 0.5)
    if colors:
        top = max(colors.values())
        chosen = ranked({k: v for k, v in colors.items() if v >= 0.34 * top}, 1.5, 4)
        if chosen:
            result["colors"] = chosen
    chosen_patterns = [p for p, n in patterns.most_common(3) if n >= 2]
    if chosen_patterns:
        result["patterns"] = chosen_patterns

    lower = linked.lower()
    negative = re.search(r"\b(?:no|not|little|slight|minimal|lacks?|without)\b[^.]{0,30}\bdimorph|monomorphic|"
                         r"sexes (?:are )?(?:alike|similar|identical)|sexes look (?:alike|similar)|"
                         r"(?:males and females|both sexes) (?:are|look) (?:alike|similar|identical)", lower)
    positive = re.search(r"sexually dimorphic|sexual dimorphism|sexes differ|"
                         r"\bfemales? (?:is|are) (?:duller|drabber|paler|browner|less colou?rful|plainer)|"
                         r"\bmales? (?:is|are) (?:brighter|more colou?rful|more brightly)", lower)
    if negative:
        result["sex_looks"] = "similar"
    elif positive:
        result["sex_looks"] = "different"
    size = re.search(r"\b(males?|females?)\b(?: are| is)?(?: generally| usually| slightly| much| significantly|"
                     r" noticeably| considerably| typically)? (larger|bigger|heavier|smaller|lighter)\b", lower)
    if size:
        larger = size.group(2) in ("larger", "bigger", "heavier")
        male = size.group(1).startswith("male")
        result["sex_size"] = "male_larger" if larger == male else "female_larger"

    for m in LENGTH_RE.finditer(linked):
        before = linked[max(0, m.start() - 30): m.start()].lower()
        after = linked[m.end(): m.end() + 15].lower()
        unit = {"mm": 0.1, "cm": 1.0, "m": 100.0}[m.group(3)]
        low = float(m.group(1)) * unit
        high = float(m.group(2)) * unit if m.group(2) else low
        value = round((low + high) / 2, 1)
        if not 0.1 <= value <= 3500 or re.search(r"tail|egg|wing |bill|horn|tusk|antler|ear|leg|neck|culmen", before):
            continue
        if re.search(r"wing ?span(?: of| is| up to| about| around| ranges from|:)?[^.;]{0,12}$", before):
            result.setdefault("wingspan_cm", value)
        elif (re.search(r"(?:measures?|measuring|body length of|total length of|length of|grows? to)[^.;]{0,15}$",
                        before) or re.match(r"\s*(?:\([^)]*\)\s*)?(?:long|in (?:total |body )?length)\b", after)):
            result.setdefault("length_cm", value)
    return result


def plausible_length(t: Traits, length_cm: float) -> bool:
    """Rejects free-text lengths that do not fit the body mass (a raven's "6.6 cm" is its
    bill). Bird length is roughly 4.8 cm × mass(g)^(1/3)."""
    if not t.mass_g:
        return True
    return 0.5 <= length_cm / (4.8 * t.mass_g ** (1 / 3)) <= 2.5


def fetch_wikipedia(taxa: dict[int, dict], wanted: list[int], cache: Path) -> dict[int, dict]:
    """Description traits for the wanted taxa from the English Wikipedia article
    found under the scientific name (following redirects). Cached per name."""
    cache_file = cache / "wikipedia_descriptions.jsonl"
    done: dict[str, dict | None] = {}
    if cache_file.exists():
        for line in cache_file.read_text().splitlines():
            entry = json.loads(line)
            done[entry["name"]] = entry["traits"]
    names = [taxa[t]["name"] for t in wanted]
    todo = [n for n in dict.fromkeys(names) if n not in done]
    log(f"Wikipedia: {len(done)} cached, {len(todo)} to fetch")
    batches = [todo[i:i + 50] for i in range(0, len(todo), 50)]

    def run(batch):
        params = {"action": "query", "prop": "revisions", "rvprop": "content", "rvslots": "main",
                  "titles": "|".join(batch), "redirects": "1", "format": "json", "formatversion": "2"}
        request = urllib.request.Request(WIKIPEDIA_API + "?" + urllib.parse.urlencode(params),
                                         headers={"User-Agent": USER_AGENT})
        for attempt in range(8):
            try:
                with urllib.request.urlopen(request, timeout=120) as response:
                    data = json.load(response)
                break
            except Exception as error:  # noqa: BLE001
                if attempt == 7:
                    log(f"  giving up on a batch: {error}")
                    return {}
                retry = getattr(error, "headers", None) and error.headers.get("Retry-After")
                time.sleep(float(retry) + 1 if retry and retry.isdigit() else 10 * (attempt + 1))
        query = data.get("query", {})
        title_of = {n: n for n in batch}
        for key in ("normalized", "redirects"):
            mapping = {e["from"]: e["to"] for e in query.get(key, [])}
            title_of = {n: mapping.get(t, t) for n, t in title_of.items()}
        pages = {p["title"]: p for p in query.get("pages", [])}
        out = {}
        for name, title in title_of.items():
            page = pages.get(title)
            text = None
            if page and not page.get("missing") and page.get("revisions"):
                text = page["revisions"][0]["slots"]["main"]["content"]
            if not text or title == name.split(" ")[0] or not is_species_article(text, name):
                out[name] = None
            else:
                out[name] = analyse_description(text) or {}
        return out

    # One request at a time: Wikimedia rate-limits content queries per client.
    with open(cache_file, "a") as out:
        for n, result in enumerate(map(run, batches), 1):
            for name, traits in result.items():
                done[name] = traits
                out.write(json.dumps({"name": name, "traits": traits}) + "\n")
            if n % 50 == 0:
                out.flush()
                log(f"  {n}/{len(batches)} batches")
    return {t: done[taxa[t]["name"]] for t in wanted if done.get(taxa[t]["name"])}


# ---------------------------------------------------------------------------

NOTE_SCHEMA = """
DROP TABLE IF EXISTS taxon_note;
CREATE TABLE taxon_note (
    taxon_id INTEGER NOT NULL,
    language TEXT NOT NULL,         -- en | de
    position INTEGER NOT NULL,
    kind TEXT NOT NULL,             -- sexes | defence | behaviour | notable
    text TEXT NOT NULL,             -- one sentence, from wikipedia_facts/
    PRIMARY KEY (taxon_id, language, position)
) WITHOUT ROWID;
"""

SCHEMA = """
DROP TABLE IF EXISTS taxon_trait;
CREATE TABLE taxon_trait (
    taxon_id INTEGER PRIMARY KEY,
    mass_g REAL,                    -- adult body mass
    length_cm REAL,                 -- adult length, see length_kind
    length_kind TEXT,               -- total | body (head and body) | svl (snout-vent) | standard | fork
    wingspan_cm REAL,
    sex_size TEXT,                  -- male_larger | female_larger | similar
    sex_looks TEXT,                 -- different | similar (colour/plumage)
    colors TEXT,                    -- comma list, main colour first: black,white,grey,brown,orange,red,…
    patterns TEXT,                  -- comma list: spots,stripes,bands,mottled,iridescent
    habitats TEXT,                  -- comma list: forest,woodland,shrubland,grassland,desert,rock,wetland,
                                    --   freshwater,coast,sea,reef,urban
    lifestyle TEXT,                 -- comma list: ground,trees,water,air,underground
    activity TEXT,                  -- comma list: day,twilight,night
    diet TEXT,                      -- comma list, main first: invertebrates,vertebrates,fish,carrion,fruit,
                                    --   seeds,nectar,plants,plankton,omnivore
    migration INTEGER,              -- 1 sedentary, 2 partial migrant, 3 migratory (birds)
    biomes TEXT,                    -- "savanna:62,desert:20": share (%) of the range in each biome
    lifespan_y REAL,                -- maximum recorded lifespan (years; often in captivity)
    young REAL,                     -- young (or eggs) per litter or clutch, average
    broods_per_year REAL,           -- litters or clutches per year
    gestation_d REAL,               -- pregnancy (days, mammals)
    incubation_d REAL,              -- egg incubation (days, birds and reptiles)
    maturity_d REAL,                -- age at sexual maturity (days)
    group_size REAL,                -- usual social group size (mammals)
    home_range_km2 REAL,            -- home range of one animal or group (mammals)
    birth TEXT,                     -- eggs | live | larvae (eggs hatching into tadpoles or larvae)
    depth_min_m REAL,               -- depth range (fish)
    depth_max_m REAL,
    danger TEXT,                    -- venomous | bites | poisonous (to eat; fish)
    iucn_status TEXT,               -- IUCN Red List: LC | NT | VU | EN | CR | EW | EX | DD
    weaning_d REAL,                 -- age at weaning (days, mammals)
    hibernates INTEGER,             -- 1 hibernates or goes into torpor, 0 does not (mammals)
    elevation_min_m REAL,           -- elevation range (mammals)
    elevation_max_m REAL,
    openness TEXT,                  -- dense | semi_open | open habitat (birds)
    nest TEXT,                      -- birds: parasite | mound | nest types (scrape,platform,cup,dome,tunnel,
                                    --   excavated,cavity,hanging) then sites (ground,trees,shrubs,cliffs,
                                    --   burrow,water,termite)
    social TEXT,                    -- solitary | pairs | groups | colonies
    parental_care TEXT,             -- none | female | male | both | cooperative (helpers besides the parents)
    life_cycle TEXT,                -- complete (egg, larva, pupa, adult) | incomplete (egg, nymph, adult) | direct
    larval_diet TEXT,               -- comma list like diet, for larvae, caterpillars, nymphs or tadpoles
    development_d REAL,             -- days from egg to adult
    adult_lifespan_d REAL,          -- how long the adult stage lives (insects)
    lifespan_typical_y REAL,        -- usual lifespan in the wild
    sources TEXT                    -- comma list of datasets that contributed
) WITHOUT ROWID;
"""


def update_biomes(args) -> None:
    """Re-measures the biomes of every taxon with a range map, then converts those of fully
    aquatic animals again (aquatic_biomes.py). Taxa without a map keep theirs (freshwater
    fish whose map was dropped keep their waters)."""
    con = sqlite3.connect(args.database)
    taxa = {tid for (tid,) in con.execute("SELECT id FROM taxon")}
    raster = build_biome_raster(fetch(args.cache_dir, "ecoregions"), args.cache_dir)
    rows = [(tid, ",".join(f"{k}:{v}" for k, v in shares.items()))
            for tid, shares in compute_biomes(args.ranges, raster, taxa, args.jobs, con).items()]
    con.executemany("INSERT INTO taxon_trait (taxon_id, biomes, sources) VALUES (?, ?, 'RESOLVE') "
                    "ON CONFLICT(taxon_id) DO UPDATE SET biomes = excluded.biomes", rows)
    log(f"  biomes of {len(rows)} taxa re-measured")
    ranges_con = sqlite3.connect(args.ranges)
    log(f"  Biomes of fully aquatic animals: {dict(apply_aquatic_biomes(con, ranges=ranges_con))}")
    ranges_con.close()
    con.commit()
    con.execute("VACUUM")
    con.close()


def main() -> None:
    here = Path(__file__).resolve().parent
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--cache-dir", type=Path, default=here / ".cache" / "traits")
    p.add_argument("--database", type=Path, default=here.parent / "AnimalGuide" / "Resources" / "AnimalGuide.sqlite")
    p.add_argument("--ranges", type=Path, default=here.parent / "AnimalGuide" / "Resources" / "AnimalRanges.sqlite")
    p.add_argument("--links", type=Path, default=here / "taxon_links.csv.gz",
                   help="Ids in other databases, written by build_links.py")
    p.add_argument("--notes", type=Path, default=here.parent / "AnimalGuide" / "Resources" / "AnimalNotes.sqlite",
                   help="Where to write the notes read from Wikipedia (a separate file keeps the catalog small)")
    p.add_argument("--wikipedia-facts", type=Path, default=here / "wikipedia_facts",
                   help="Facts read from Wikipedia articles (wikipedia_facts.py)")
    p.add_argument("--skip-wikipedia", action="store_true", help="Leave out colours etc. from Wikipedia")
    p.add_argument("--wikipedia-min-observations", type=int, default=500,
                   help="Invertebrates need this many iNaturalist observations to be looked up "
                        "on Wikipedia (vertebrates are always looked up)")
    p.add_argument("--plumage-threshold", type=float, default=6.0,
                   help="Male-female plumage score difference (Dale et al. 2015) that counts as "
                        "'sexes look different'")
    p.add_argument("--size-ratio", type=float, default=1.15,
                   help="Male/female mass or length ratio that counts as a size difference")
    p.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    p.add_argument("--biomes-only", action="store_true",
                   help="Only re-measure the biomes of the taxa with a range map in the existing taxon_trait "
                        "table (after the range maps changed, e.g. clip_ranges.py)")
    args = p.parse_args()
    cache = args.cache_dir
    if args.biomes_only:
        update_biomes(args)
        return

    con = sqlite3.connect(args.database)
    taxa = {tid: {"name": name, "group": group, "obs": obs, "order": order}
            for tid, name, group, obs, order in con.execute(
                'SELECT id, scientific_name, iconic_group, observation_count, "order" FROM taxon')}
    log(f"{len(taxa)} taxa in {args.database.name}")
    traits: dict[int, Traits] = defaultdict(Traits)
    match = Matcher(taxa)

    load_links(args.links, match, traits)
    # Order matters: the first source to set a field wins (unless it overrides).
    load_avonet(fetch(cache, "avonet"), match, traits)
    load_elton_birds(fetch(cache, "elton_birds"), match, traits)
    load_combine(fetch(cache, "combine"), match, traits)
    load_pantheria(fetch(cache, "pantheria"), match, traits)
    load_elton_mammals(fetch(cache, "elton_mammals"), match, traits)
    load_nests(fetch(cache, "nests"), match, traits)
    load_squambase(fetch(cache, "squambase"), match, traits)
    load_amniote(fetch(cache, "amniote"), match, traits)
    load_amphibio(fetch(cache, "amphibio"), match, traits)
    load_anage(fetch(cache, "anage"), match, traits)
    load_lizards(fetch(cache, "lizards"), match, traits)
    load_fishbase(fetch(cache, "fishbase_species"), fetch(cache, "fishbase_ecology"), match, traits)
    load_plumage(fetch(cache, "plumage"), match, traits, args.plumage_threshold)
    load_cobreed(fetch(cache, "cobreed"), match, traits)
    notes: list[tuple] = []
    load_wikipedia_facts(args.wikipedia_facts, taxa, traits, notes)
    for source, n in match.matched.most_common():
        log(f"  {source}: {n} rows matched")
    for t in traits.values():
        derive_sex_size(t, args.size_ratio)
    # Birds (and reptiles with an incubation time) lay eggs; mammals give birth, except the
    # egg-laying monotremes.
    for tid, taxon in taxa.items():
        if tid in traits and traits[tid].birth is None and (traits[tid].young or traits[tid].incubation_d
                                                             or traits[tid].gestation_d):
            if taxon["group"] == "Aves" or taxon["order"] == "Monotremata" or traits[tid].incubation_d:
                traits[tid].birth = "eggs"
            elif taxon["group"] == "Mammalia":
                traits[tid].birth = "live"

    raster = build_biome_raster(fetch(cache, "ecoregions"), cache)
    for tid, shares in compute_biomes(args.ranges, raster, set(taxa), args.jobs, con).items():
        traits[tid].biomes = shares
        if "RESOLVE" not in traits[tid].sources:
            traits[tid].sources.append("RESOLVE")

    if not args.skip_wikipedia:
        vertebrates = {"Mammalia", "Aves", "Reptilia", "Amphibia", "Actinopterygii"}
        wanted = [tid for tid, t in sorted(taxa.items(), key=lambda kv: -kv[1]["obs"])
                  if t["group"] in vertebrates or t["obs"] >= args.wikipedia_min_observations]
        for tid, found in fetch_wikipedia(taxa, wanted, cache).items():
            t = traits[tid]
            for field in ("colors", "patterns", "sex_looks", "sex_size", "wingspan_cm"):
                t.set(field, found.get(field), "Wikipedia")
            # Free-text lengths are only trusted where no dataset has lengths (mammal
            # articles mix head-body, tail and shoulder heights).
            if found.get("length_cm") and t.length_cm is None and taxa[tid]["group"] not in (
                    "Mammalia", "Reptilia", "Amphibia", "Actinopterygii") and plausible_length(t, found["length_cm"]):
                t.set("length_cm", found["length_cm"], "Wikipedia")
                t.length_kind = "total"

    rows = []
    for tid, t in traits.items():
        if tid not in taxa:
            continue
        lists = {f: ",".join(getattr(t, f)) if getattr(t, f) else None for f in LIST_FIELDS}
        biomes = ",".join(f"{k}:{v}" for k, v in t.biomes.items()) if t.biomes else None
        life = tuple(round(v, 1) if isinstance(v, float) else ",".join(v) if isinstance(v, list) else v
                     for v in (getattr(t, f) for f in LIFE_FIELDS))
        rows.append((tid, t.mass_g and round(t.mass_g, 3 if t.mass_g < 10 else 1), t.length_cm, t.length_kind,
                     t.wingspan_cm, t.sex_size, t.sex_looks, lists["colors"], lists["patterns"], lists["habitats"],
                     lists["lifestyle"], lists["activity"], lists["diet"], t.migration, biomes, *life,
                     ",".join(t.sources) or None))
    con.executescript(SCHEMA)
    con.executemany(f"INSERT INTO taxon_trait VALUES ({','.join('?' * len(rows[0]))})", rows)
    bird_colors, bird_variants = apply_plumage(con)
    log(f"  Han et al. 2026: added colors to {bird_colors:,} birds and plumage details for {bird_variants:,}")
    log(f"  LepTraits 1.0: added wingspans to {apply_wingspans(con):,} butterflies")
    for dataset, counts in apply_supplemental_traits(con).items():
        log(f"  {dataset}: {dict(counts)}")
    # After the supplemental datasets, which can add lifestyles.
    log(f"  AVONET primary lifestyle first: {apply_bird_lifestyle(con):,} birds")
    ranges_con = sqlite3.connect(args.ranges)
    log(f"  Biomes of fully aquatic animals: {dict(apply_aquatic_biomes(con, ranges=ranges_con))}")
    # Land animals' maps to land plus a coastal band, sea animals' maps off the land.
    land_sea = apply_land_sea(con, ranges_con, raster, here / ".cache" / "ne_10m_admin_0_countries.zip", args.jobs)
    log(f"  Land and sea ranges: {dict(land_sea)}")
    ranges_con.execute("VACUUM")
    ranges_con.close()
    con.execute("DROP TABLE IF EXISTS taxon_note")
    notes_db = sqlite3.connect(args.notes)
    notes_db.executescript(NOTE_SCHEMA)
    notes_db.executemany("INSERT INTO taxon_note VALUES (?, ?, ?, ?, ?)", notes)
    notes_db.commit()
    notes_db.execute("VACUUM")
    notes_db.close()
    log(f"Wrote {len(notes)} notes to {args.notes.name}")
    con.execute("INSERT OR REPLACE INTO meta VALUES ('traits_built_at', ?)",
                (time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),))
    con.commit()

    columns = ["mass_g", "length_cm", "sex_size", "sex_looks", "colors", "patterns", "habitats", "lifestyle",
               "activity", "diet", "migration", "biomes", *LIFE_FIELDS]
    for column in columns:
        n = con.execute(f"SELECT count(*) FROM taxon_trait WHERE {column} IS NOT NULL").fetchone()[0]
        log(f"  {column}: {n} taxa")
    con.execute("VACUUM")
    con.close()
    log(f"Wrote {len(rows)} trait rows to {args.database}")


if __name__ == "__main__":
    main()
