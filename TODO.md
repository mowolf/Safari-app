# TODO

Ideas and open points to review later. Done so far: photo app icons with a picker,
home screen widget, iCloud sync, offline download, introduction, tags and wishlist,
sighting notes and photos, photo identification, domestic animals.

## Feature ideas

- **Scan the photo library for sightings (open).** Find the animal and plant photos in the
  library and suggest sightings to confirm. Plan: PhotoKit read access (already asked for
  "photos of this day") plus Vision `VNClassifyImageRequest` to pick photos labelled
  animal/bird/mammal/insect/plant/flower/tree/mushroom; only those go through BioCLIP.
  Run in batches in the background (`BGProcessingTask` for big libraries) and remember
  results by `PHAsset.localIdentifier` + model version so no photo is scanned twice. A
  review list: photo, top suggestion, Confirm / pick another / Skip; Confirm adds the
  sighting with the photo, date and place like Identify Photo does. Skip photos already
  attached to sightings, and anything without a clear match.
- **Trip packs.** Save dates, regions, a wishlist and offline downloads for a trip. Show
  its sightings on a map, along with new species and a trip summary.
- **Optional iNaturalist verification.** Let people link a sighting to an existing
  iNaturalist observation first. Later offer account connection and opt-in submission
  with a photo and location review. Show iNaturalist's identification and Research
  Grade separately from the name saved in Animal Guide.
- **Camera and photo export.** Take a photo from the sighting editor and offer to save
  a copy to Photos.
- **Share card.** Render an animal (photo, name, date and place seen) or the life list total
  as an image for sharing on social media.
- **Sightings map.** All sightings with a GPS position on one map, filterable by group or trip.
- **Checklists and badges.** Lists such as the Big Five, the "Ugly Five" or the endemic birds
  of a country, with progress and a badge when complete.


## Before App Store submission

- **App Store Connect listing:** texts, settings and the remaining steps are in
  [`appstore/README.md`](appstore/README.md).
- **CloudKit schema in production.** TestFlight and App Store builds use the production
  CloudKit environment, which only accepts record types and fields deployed there; anything
  missing fails with "Failed to modify some records". Development only learns a field once a
  record with a value for it is saved, so the full schema is kept in `CloudKit/schema.ckdb`:
  `xcrun cktool import-schema --team-id A6XJ4R7PFK --container-id iCloud.com.mowolf.AnimalGuide
  --environment development --file CloudKit/schema.ckdb`, then CloudKit Console → Deploy Schema
  Changes. Add new model properties there too (Bool/Int → INT64, Double → DOUBLE, Date →
  TIMESTAMP, String/UUID/to-one → STRING, Data → BYTES plus `<name>_ckAsset` ASSET).

- In App Store Connect, keep *Make this app available on Mac* (Apple silicon) enabled under Pricing and Availability.
- **Photo licences.** Animal photos are loaded from iNaturalist with the photographer's licence;
  some are CC BY-NC. Keep the app free (or switch to commercially licensed photos) and credit
  iNaturalist in the App Store description. The credit on the animal page is cut to one line.
- **Accessibility pass** with large text and VoiceOver, especially the animal finder tiles.

## Code

- **Review notes (Dec 2026), not fixed yet.**
  - Explore's search results ignore *Hide Seen* and *Only With Common Names*, which the
    species lists and finder results apply.

- **Range maps reach far into the sea.** iNaturalist's range maps are built from H3 cells and
  for widespread land animals cover lots of open ocean (cosmopolitan species, island-hopping
  pets and pests). `build_traits.py` drops the sea share from a range's biomes only when it
  is under 50 %, so the house mouse shows "sea 71 %", and about 2,400 land mammals,
  reptiles, amphibians, insects and arachnids show 30 % sea or more (brown rat, house fly,
  house gecko, honey bee …). Everything that reads the shapes inherits this: the biome
  filter and page section, "lives here" for a pinned place (a point at sea counts as in
  range), photo identification's location prior, and the drawn maps. Fix in the
  pipeline: clip ranges of non-marine species (no `sea`/`coast`/`reef` habitat, not a
  marine group) to land plus a coastal buffer before encoding and before measuring
  biomes, then rebuild the range files and biomes.
- **Native Mac app.** The Mac currently runs the iPad app. A Mac Catalyst build would get a real Mac
  window, menus and alternate icons, but needs its own archive and upload in the TestFlight workflow.

- **Tests.** `AnimalGuideTests` (Swift Testing, run in CI) covers the animal finder's ranking,
  tally, options and preview; the list and life list filters; life list export/import, merging
  into an existing list (sightings, photos, unidentified sightings, tags) and the duplicate
  merging of records and wishlists; the iNaturalist/eBird CSV parsing and matching; merging several
  selected regions (`withoutNested`, observation sums, endemics, search); the catalog search index;
  and photo ID's clear-match rule. Still untested: photo identification's scoring (`identify`
  needs the Core ML model and the iNaturalist API; extracting the scoring into a pure function
  would make it testable), the location filter and range lookups, trait loading for several
  regions, the browse hierarchy (`BrowseNode.nextLevel`), sighting photo processing, the widget
  snapshot and iCloud sync, and UI tests.
- **App size.** The app is about 700 MB: the catalogs, range maps, names and sounds
  (about 300 MB) plus the photo-ID model (about 300 MB) and its species tables (80 MB).
  Over 200 MB the App Store asks before downloading on mobile data; consider on-demand
  resources (e.g. the model on first use of Identify Photo) or trimming invertebrates.
- **Widget rework (later).** Tapping the widget only opens the app; it could open the life
  list or the tapped animal. The widget may need a broader rework; not a priority.
- **Offline download in the background (later).** It currently needs the app open (screen stays on).
  A background `URLSession` could keep downloading photos when the app is closed.
