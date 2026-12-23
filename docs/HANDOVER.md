# Handover (Dec 22, 2026)

Read `CLAUDE.md` first (commit to `main`, push, check the `Build` workflow; German strings via
`Tools/make_xcstrings.py`). Open items and ideas live in `TODO.md`; pipeline docs in
`DataPipeline/README.md`.

## State
- Everything is on `main`; `Build` runs the app build plus the unit tests
  (`AnimalGuideTests`, Swift Testing; run locally with `xcodebuild test` on an iPhone simulator).
- Catalog rebuilt on iNaturalist geomodel 2.36 (ranges repaired from 2.35/2.34), then land
  ranges clipped to land + 20 km coast (`clip_ranges.py`, shore species with a "coast"
  habitat included) and biomes re-measured (`build_traits.py --biomes-only`). Rebuild order is
  in `DataPipeline/README.md`.
- Antarctica's species come from iNaturalist observations south of 60° S
  (`antarctica_taxa.py`): 92 animals, 38 plants and lichens. The same step cuts mirrored
  polar parts off the maps (Arctic species drawn in Antarctica and the reverse).
- Country observation data fixed: small states and disputed areas no longer take their
  neighbour's iNaturalist place (Vatican City had all of Italy's animals), and countries past
  the API's 10,000-species cap are fetched per child taxon (US plants 10,000 → 31,700).
  `build_database.py` does both now; `repair_country_places.py` (and `--recount`) applied them
  to the existing catalogs. Maps that miss where a species is observed are dropped by
  `check_ranges.py` (the app shows the country list).
- Introduced and invasive species per country from GRIIS (`griis.py`): animals now have an
  origin line and the *Hide Introduced* filter too; invasive shows in red.
- Food web from GloBI (`globi.py`, `taxon_interaction` in `AnimalFoodWeb.sqlite` and
  `PlantFoodWeb.sqlite`; `AnimalGuide.sqlite` is at 96 MB of GitHub's 100 MB): eats / eaten by,
  flower visits, what lives on what; partners open across catalogs.
- Birds and frogs with few iNaturalist recordings, and Orthoptera, also have Xeno-canto ones
  (`xeno_canto.py`, from its GBIF datasets; rerun `apply` after `inat_sounds.py apply`).
- WoRMS (`worms.py`) fills habitat and length of aquatic animals; rerun it after `build_traits.py`.
- Sound lists are applied in this order: `inat_sounds.py`, `xeno_canto.py`,
  `animal_sound_archive.py`.
- 1,828 North American plants have USDA PLANTS colour, height, toxicity and leaf facts
  (`usda_plants.py`).
- 3,126 reptiles without a geomodel map have GARD expert maps (`gard_ranges.py`).
- Animal seasons (`animal_seasons.py`, `taxon_season`): "When to See" month strip; the fetch
  takes ~5 h, rerun with `--cached-only` to write what is cached.
- Plant pages show origin (WCVP native/introduced, with a *Hide Introduced Plants* filter),
  flowering/fruiting or mushroom season, mushroom features and edibility, and uses
  (`plant_native_status.py`, `plant_phenology.py`, `fungus_traits.py`, `plant_uses.py` →
  `plant_trait`).
- Photo ID: BioCLIP 2 model compiled at build time from `MLModels/`; searches animals and
  plants; "No Clear Match" below cosine 0.79 and top 35 %. After a catalog rebuild, sync the
  embedding tables: `bioclip/add_embeddings.py <catalog> <table> --sync`, and rebuild
  `LocalCounts.bin` (`local_counts.py`: how often each species is seen around a place, so photo ID
  is as good offline as online).
- Photo picker tabs (Animals, Plants, All) come from Vision labels (`NaturePhotoFilter`; bump its
  `version` when labels or thresholds change). Photos shared from other apps arrive through the
  share extension (`AnimalGuideShare`, via `SharedPhotoInbox` in the App Group) or the
  `public.image` document type in Info.plist; `RootView` opens both. TestFlight leaves the
  extension out until the variable `APP_SHARE_EXTENSION` is `enabled` (README → Share extension).
- Profile page (`UserProfile`, `UserProfileView`): the user described like a species, from the life
  list.
- Sighting times (`Sighting.minuteOfDay`, wall clock at the place) are off in TestFlight builds until the
  iCloud field is deployed and the variable `SIGHTING_TIME` is `enabled` (README → Sighting times).
- Sounds: `inat_sounds.py fetch --missing` fetches only species missing from the committed list.
- Device testing: iPhone "iPhone1" (UDID `00008150-00041D303CF0401C`). Photo-ID self-test:
  launch with `-PhotoIDSelfTest -PhotoIDFolder <folder in Documents>` (see
  `PhotoIdentificationSelfTest.swift`); don't use the phone while it runs.
- Push over HTTPS with the `gh` credentials.

## Open, small
- Endemism of some seabirds came from mirrored polar shapes (Wandering Albatross was
  "endemic to Chile"); `antarctica_taxa.py` cleared the ones it added to Antarctica, others
  may remain.
- Akrotiri and Dhekelia still share one iNaturalist place (no own place for either).
- Natural Earth draws Crimea in Russia, iNaturalist counts it in Ukraine; `check_ranges.py`
  allows 1.5° around a map for that.
- App is ~760 MB (TODO.md → App size).
