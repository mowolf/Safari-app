"""Uploads the screenshots in this folder to App Store Connect (replaces the existing ones).

<lang>/iphone/*.png → iPhone 6.9" (APP_IPHONE_67), <lang>/ipad/*.png → iPad 13" (APP_IPAD_PRO_3GEN_129),
in file name order; en → en-US, de → de-DE.

python3 upload.py
"""
import hashlib
import pathlib
import sys
import time
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).parent.parent))
from asc import call  # noqa: E402

APP = "6840270057"
VERSION = "1.0"
HERE = pathlib.Path(__file__).parent
LOCALES = {"en": "en-US", "de": "de-DE"}
DISPLAYS = {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129"}


def ok(status, res, what):
    if status >= 300:
        sys.exit(f"{what} failed ({status}): {res.get('errors') if res else res}")
    print("✓", what)
    return res


def get(path):
    return ok(*call("GET", path), f"GET {path}")["data"]


def upload(set_id, path):
    data = path.read_bytes()
    shot = ok(*call("POST", "/v1/appScreenshots", {"data": {
        "type": "appScreenshots", "attributes": {"fileName": path.name, "fileSize": len(data)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}}),
        f"  reserve {path.name}")["data"]
    for op in shot["attributes"]["uploadOperations"]:
        part = data[op["offset"]:op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=part, method=op["method"],
                                     headers={h["name"]: h["value"] for h in op["requestHeaders"]})
        urllib.request.urlopen(req).read()
    ok(*call("PATCH", f"/v1/appScreenshots/{shot['id']}", {"data": {
        "type": "appScreenshots", "id": shot["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}}),
       f"  commit {path.name}")
    return shot["id"]


version = next(v for v in get(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS")
               if v["attributes"]["versionString"] == VERSION)
localizations = {l["attributes"]["locale"]: l["id"]
                 for l in get(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")}
pending = []
for lang, locale in LOCALES.items():
    sets = {s["attributes"]["screenshotDisplayType"]: s["id"]
            for s in get(f"/v1/appStoreVersionLocalizations/{localizations[locale]}/appScreenshotSets")}
    for device, display in DISPLAYS.items():
        files = sorted((HERE / lang / device).glob("*.png"))
        if not files:
            continue
        if display in sets:
            for old in get(f"/v1/appScreenshotSets/{sets[display]}/appScreenshots"):
                ok(*call("DELETE", f"/v1/appScreenshots/{old['id']}"), f"delete old {old['attributes']['fileName']}")
        else:
            sets[display] = ok(*call("POST", "/v1/appScreenshotSets", {"data": {
                "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": display},
                "relationships": {"appStoreVersionLocalization": {"data": {
                    "type": "appStoreVersionLocalizations", "id": localizations[locale]}}}}}),
                f"{locale} {display} set")["data"]["id"]
        print(locale, display)
        pending += [upload(sets[display], f) for f in files]

# Apple processes the images after the upload; wait until each one is complete.
for shot_id in pending:
    for _ in range(60):
        state = get(f"/v1/appScreenshots/{shot_id}")["attributes"]["assetDeliveryState"]["state"]
        if state in ("COMPLETE", "FAILED"):
            break
        time.sleep(2)
    if state != "COMPLETE":
        sys.exit(f"screenshot {shot_id}: {state}")
print("✓ all screenshots processed")
