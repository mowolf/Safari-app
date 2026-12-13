"""Uploads the App Store listing in this folder to App Store Connect (safe to run again).

Sets app information (categories, content rights, age rating), name/subtitle/privacy URL and
version texts for every metadata/<locale>, copyright, App Review details, free price and
availability in all territories. App Privacy, screenshots and the build are separate (see README).

python3 push.py [--build <number>]
"""
import json
import pathlib
import sys

from asc import call

APP = "6840270057"
VERSION = "1.0"
SITE = "https://mowolf.github.io/Safari-app"
SUPPORT_URL = f"{SITE}/support/"
PRIVACY_URL = f"{SITE}/privacy/"
MARKETING_URL = f"{SITE}/"
COPYRIGHT = "2026 Moritz Wolf"
CONTACT = {"contactFirstName": "Moritz", "contactLastName": "Wolf", "contactEmail": "apps@moritzwolf.com"}
# The phone number is kept out of this public repository: it is taken from App Store Connect if
# already set, else from the REVIEW_PHONE environment variable.
HERE = pathlib.Path(__file__).parent


def ok(status, res, what):
    if status >= 300:
        sys.exit(f"{what} failed ({status}): {json.dumps(res.get('errors') if res else res, ensure_ascii=False)}")
    print("✓", what)
    return res


def get(path):
    return ok(*call("GET", path), f"GET {path}")["data"]


def text(locale, name):
    path = HERE / "metadata" / locale / f"{name}.txt"
    return path.read_text(encoding="utf-8").strip() if path.exists() else None


def upsert_localization(kind, parent_rel, parent_id, existing, locale, attributes):
    attributes = {k: v for k, v in attributes.items() if v is not None}
    match = next((x for x in existing if x["attributes"]["locale"] == locale), None)
    if match:
        body = {"data": {"type": kind, "id": match["id"], "attributes": attributes}}
        ok(*call("PATCH", f"/v1/{kind}/{match['id']}", body), f"{kind} {locale}")
    else:
        body = {"data": {"type": kind, "attributes": {"locale": locale, **attributes},
                         "relationships": {parent_rel: {"data": {"type": parent_rel + "s", "id": parent_id}}}}}
        ok(*call("POST", f"/v1/{kind}", body), f"{kind} {locale} (new)")


locales = sorted(p.name for p in (HERE / "metadata").iterdir() if p.is_dir())

# App: content rights (photos, sounds and texts from iNaturalist and Wikipedia under CC licences)
ok(*call("PATCH", f"/v1/apps/{APP}", {"data": {"type": "apps", "id": APP, "attributes": {
    "contentRightsDeclaration": "USES_THIRD_PARTY_CONTENT"}}}), "content rights")

# App information: categories, age rating, localizations
info = next(i for i in get(f"/v1/apps/{APP}/appInfos") if i["attributes"]["state"] != "READY_FOR_DISTRIBUTION")
ok(*call("PATCH", f"/v1/appInfos/{info['id']}", {"data": {"type": "appInfos", "id": info["id"], "relationships": {
    "primaryCategory": {"data": {"type": "appCategories", "id": "REFERENCE"}},
    "secondaryCategory": {"data": {"type": "appCategories", "id": "TRAVEL"}}}}}), "categories Reference / Travel")

# Questions answered with a frequency (NONE … FREQUENT_OR_INTENSE); every other one is yes/no.
FREQUENCY = {"alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
             "horrorOrFearThemes", "matureOrSuggestiveThemes", "medicalOrTreatmentInformation",
             "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity",
             "violenceCartoonOrFantasy", "violenceRealistic", "violenceRealisticProlongedGraphicOrSadistic"}
SKIP = {"kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride",
        "developerAgeRatingInfoUrl", "gracRatingClassificationNumber"}
rating = get(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")
none = {k: "NONE" if k in FREQUENCY else False for k in rating["attributes"] if k not in SKIP}
ok(*call("PATCH", f"/v1/ageRatingDeclarations/{rating['id']}", {"data": {
    "type": "ageRatingDeclarations", "id": rating["id"], "attributes": none}}), "age rating (all none → 4+)")

existing = get(f"/v1/appInfos/{info['id']}/appInfoLocalizations")
for locale in locales:
    upsert_localization("appInfoLocalizations", "appInfo", info["id"], existing, locale, {
        "name": text(locale, "name"), "subtitle": text(locale, "subtitle"), "privacyPolicyUrl": PRIVACY_URL})

# Version
version = next(v for v in get(f"/v1/apps/{APP}/appStoreVersions?filter[platform]=IOS")
               if v["attributes"]["versionString"] == VERSION)
ok(*call("PATCH", f"/v1/appStoreVersions/{version['id']}", {"data": {
    "type": "appStoreVersions", "id": version["id"], "attributes": {"copyright": COPYRIGHT}}}), "copyright")

existing = get(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
for locale in locales:
    upsert_localization("appStoreVersionLocalizations", "appStoreVersion", version["id"], existing, locale, {
        "description": text(locale, "description"), "keywords": text(locale, "keywords"),
        "promotionalText": text(locale, "promotional_text"),
        "supportUrl": SUPPORT_URL, "marketingUrl": MARKETING_URL})

# App Review information
import os
notes = (HERE / "review-notes.md").read_text(encoding="utf-8").split("\n", 2)[2].strip()
review = {**CONTACT, "notes": notes, "demoAccountRequired": False}
status, res = call("GET", f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail")
if status == 200 and res["data"]:
    if not res["data"]["attributes"].get("contactPhone") and os.environ.get("REVIEW_PHONE"):
        review["contactPhone"] = os.environ["REVIEW_PHONE"]
    ok(*call("PATCH", f"/v1/appStoreReviewDetails/{res['data']['id']}", {"data": {
        "type": "appStoreReviewDetails", "id": res["data"]["id"], "attributes": review}}), "review details")
elif not os.environ.get("REVIEW_PHONE"):
    print("✗ review details skipped: App Store Connect requires a phone number, set REVIEW_PHONE='+49 …'")
else:
    review["contactPhone"] = os.environ["REVIEW_PHONE"]
    ok(*call("POST", "/v1/appStoreReviewDetails", {"data": {"type": "appStoreReviewDetails", "attributes": review,
        "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version["id"]}}}}}),
       "review details (new)")

# Price: free, based on the United States
status, prices = call("GET", f"/v1/appPriceSchedules/{APP}/manualPrices")
if status != 200 or not prices["data"]:
    points = get(f"/v1/apps/{APP}/appPricePoints?filter[territory]=USA&limit=200")
    free = next(p for p in points if float(p["attributes"]["customerPrice"]) == 0)
    ok(*call("POST", "/v1/appPriceSchedules", {
        "data": {"type": "appPriceSchedules", "relationships": {
            "app": {"data": {"type": "apps", "id": APP}},
            "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
            "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
        "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None}, "relationships": {
            "appPricePoint": {"data": {"type": "appPricePoints", "id": free["id"]}}}}]}), "price: free")

# Availability: every territory, and new ones automatically
if call("GET", f"/v1/apps/{APP}/appAvailabilityV2")[0] != 200:
    territories = get("/v1/territories?limit=200")
    ok(*call("POST", "/v2/appAvailabilities", {
        "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True}, "relationships": {
            "app": {"data": {"type": "apps", "id": APP}},
            "territoryAvailabilities": {"data": [{"type": "territoryAvailabilities", "id": f"${{{t['id']}}}"}
                                                 for t in territories]}}},
        "included": [{"type": "territoryAvailabilities", "id": f"${{{t['id']}}}", "attributes": {"available": True},
                      "relationships": {"territory": {"data": {"type": "territories", "id": t["id"]}}}}
                     for t in territories]}), f"availability: {len(territories)} territories")

# Build
if "--build" in sys.argv:
    number = sys.argv[sys.argv.index("--build") + 1]
    build = get(f"/v1/builds?filter[app]={APP}&filter[version]={number}&filter[preReleaseVersion.version]={VERSION}")[0]
    ok(*call("PATCH", f"/v1/appStoreVersions/{version['id']}/relationships/build", {
        "data": {"type": "builds", "id": build["id"]}}), f"build {number}")
