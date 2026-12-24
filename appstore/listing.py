"""Reads the App Store texts from metadata/<locale>.md (a "## Field" heading, then a text block)."""
import pathlib
import re

FOLDER = pathlib.Path(__file__).parent / "metadata"
LIMITS = {"name": 30, "subtitle": 30, "promotional_text": 170, "keywords": 100, "description": 4000}


def locales():
    return sorted(p.stem for p in FOLDER.glob("*.md"))


def texts(locale):
    """Every field in LIMITS; raises if one is missing, repeated or empty."""
    source = (FOLDER / f"{locale}.md").read_text(encoding="utf-8")
    found = re.findall(r"^## ([^\n]+)\n+```text\n(.*?)\n```$", source, re.M | re.S)
    fields = {title.strip().lower().replace(" ", "_"): body.strip() for title, body in found}
    if len(found) != len(LIMITS) or set(fields) != set(LIMITS) or not all(fields.values()):
        raise ValueError(f"metadata/{locale}.md needs exactly these filled sections: {', '.join(LIMITS)}")
    return fields
