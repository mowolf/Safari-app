"""Generate the deployment settings without committing Apple account configuration."""
import json
import os
import re
from pathlib import Path
from urllib.parse import urlsplit

team = os.environ.get("APPLE_TEAM_ID", "").strip()
install = os.environ.get("INSTALL_URL", "").strip()
if team and not re.fullmatch(r"[A-Z0-9]{10}", team):
    raise SystemExit("APPLE_TEAM_ID must be the 10-character Apple Developer Team ID.")
if install:
    url = urlsplit(install)
    if url.scheme != "https" or url.netloc not in {"apps.apple.com", "testflight.apple.com"} or not url.path.strip("/"):
        raise SystemExit("INSTALL_URL must be an Apple App Store or TestFlight link.")

site = Path("site")
well_known = site / ".well-known"
well_known.mkdir(exist_ok=True)
details = []
if team:
    details.append({"appIDs": [f"{team}.com.mowolf.AnimalGuide"], "components": [{"/": "/Safari-app/animal/"}]})
(well_known / "apple-app-site-association").write_text(
    json.dumps({"applinks": {"details": details}}) + "\n", encoding="utf-8"
)
(site / "distribution.json").write_text(json.dumps({"installURL": install or None}) + "\n", encoding="utf-8")
