"""Companion catalog files next to AnimalGuide.sqlite.

GitHub refuses files over 100 MB, so tables that are only read by key live in their own
files: `AnimalNames.sqlite` (`vernacular_name`), `AnimalSounds.sqlite` (`taxon_sound`,
`taxon_sound_count`) and `AnimalFoodWeb.sqlite`/`PlantFoodWeb.sqlite` (`taxon_interaction`). The app ATTACHes them to the catalog connection, so its queries name
the tables without a schema, as if they were in the catalog.
"""
from __future__ import annotations

import re
import sqlite3
from pathlib import Path

NAMES = "AnimalNames.sqlite"
NAMES_TABLES = ["vernacular_name"]
SOUNDS = "AnimalSounds.sqlite"
SOUNDS_TABLES = ["taxon_sound", "taxon_sound_count"]
FOOD_WEB = {"animals": "AnimalFoodWeb.sqlite", "plants": "PlantFoodWeb.sqlite"}
FOOD_WEB_TABLES = ["taxon_interaction"]


def companion_path(database: Path, name: str) -> Path:
    return database.with_name(name)


def _tables(connection: sqlite3.Connection, schema: str) -> dict[str, str]:
    return dict(connection.execute(f"SELECT name, sql FROM {schema}.sqlite_schema WHERE type = 'table'"))


def _copy(connection: sqlite3.Connection, source: str, target: str, tables: list[str]) -> None:
    schemas = _tables(connection, source)
    for table in tables:
        sql = re.sub(r"^\s*CREATE TABLE\s+\"?\w+\"?", f"CREATE TABLE {target}.{table}", schemas[table], count=1)
        connection.execute(f"DROP TABLE IF EXISTS {target}.{table}")
        connection.execute(sql)
        connection.execute(f"INSERT INTO {target}.{table} SELECT * FROM {source}.{table}")


def move_out(database: Path, companion: Path, tables: list[str]) -> None:
    """Moves `tables` from the catalog into a fresh companion file."""
    companion.unlink(missing_ok=True)
    connection = sqlite3.connect(database)
    connection.execute("ATTACH DATABASE ? AS companion", (str(companion),))
    connection.execute("PRAGMA companion.journal_mode = OFF")
    _copy(connection, "main", "companion", tables)
    for table in tables:
        connection.execute(f"DROP TABLE main.{table}")
    connection.commit()
    connection.execute("DETACH DATABASE companion")
    connection.execute("VACUUM")
    connection.close()
    with sqlite3.connect(companion) as other:
        other.execute("VACUUM")


def move_in(database: Path, companion: Path, tables: list[str]) -> bool:
    """Copies `tables` back into the catalog so a script can update them, unless the catalog
    already has them (a fresh build_database.py run). False if neither has them."""
    connection = sqlite3.connect(database)
    present = _tables(connection, "main")
    if all(table in present for table in tables):
        connection.close()
        return True
    if not companion.exists():
        connection.close()
        return False
    connection.execute("ATTACH DATABASE ? AS companion", (str(companion),))
    if not all(table in _tables(connection, "companion") for table in tables):
        connection.close()
        return False
    _copy(connection, "companion", "main", tables)
    connection.commit()
    connection.close()
    return True
