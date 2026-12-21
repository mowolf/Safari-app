"""The `plant_trait` table of the plant catalog, shared by the plant attribute scripts
(`plant_native_status.py`, `fungus_traits.py`, `plant_uses.py`, `plant_phenology.py`).

One row per taxon with at least one attribute; lists are comma-separated keywords the app
maps to localized labels. `sources` lists the scripts' source keys, comma-separated.
"""

import sqlite3

SCHEMA = """
CREATE TABLE IF NOT EXISTS plant_trait (
    taxon_id INTEGER PRIMARY KEY,
    -- iNaturalist phenology: 12 digits (Jan..Dec), month count scaled to the peak month (0-9)
    flowering TEXT,
    fruiting TEXT,                  -- fruits or seeds; fungi: fruiting bodies observed
    season_hemisphere TEXT,         -- 'N' or 'S': where the months were counted
    -- Wikipedia mycomorphbox (fungi)
    hymenium TEXT,                  -- gills, pores, teeth, smooth, ridges, gleba
    cap TEXT,                       -- convex, flat, conical, ...
    attachment TEXT,                -- free, adnate, decurrent, ...
    stipe TEXT,                     -- ring, volva, bare, ...
    spore_print TEXT,               -- white, brown, ...
    ecology TEXT,                   -- mycorrhizal, saprotrophic, parasitic
    edibility TEXT,                 -- choice, edible, inedible, poisonous, deadly, psychoactive, unknown
    -- Wikidata P1672 "this taxon is source of" / P1582 "natural product of taxon" (CC0)
    uses TEXT,                      -- fruit, nut, vegetable, spice, wood, ...
    sources TEXT
)
"""


def ensure_table(db: sqlite3.Connection) -> None:
    db.execute(SCHEMA)


def set_sources(db: sqlite3.Connection, taxon_id: int, source: str) -> None:
    """Adds a source key to the taxon's `sources` list (once)."""
    current = db.execute("SELECT sources FROM plant_trait WHERE taxon_id = ?", (taxon_id,)).fetchone()
    keys = [k for k in ((current or [None])[0] or "").split(",") if k]
    if source not in keys:
        keys.append(source)
        db.execute("UPDATE plant_trait SET sources = ? WHERE taxon_id = ?", (",".join(keys), taxon_id))


def clear_source(db: sqlite3.Connection, source: str, columns: list[str]) -> None:
    """Empties a script's columns and its source key before it writes them again."""
    ensure_table(db)
    db.execute(f"UPDATE plant_trait SET {', '.join(f'{c} = NULL' for c in columns)}")
    for taxon_id, sources in db.execute("SELECT taxon_id, sources FROM plant_trait").fetchall():
        keys = [k for k in (sources or "").split(",") if k and k != source]
        db.execute("UPDATE plant_trait SET sources = ? WHERE taxon_id = ?", (",".join(keys) or None, taxon_id))


def drop_empty_rows(db: sqlite3.Connection) -> None:
    columns = [row[1] for row in db.execute("PRAGMA table_info(plant_trait)") if row[1] not in ("taxon_id", "sources")]
    db.execute(f"DELETE FROM plant_trait WHERE {' AND '.join(f'{c} IS NULL' for c in columns)}")
