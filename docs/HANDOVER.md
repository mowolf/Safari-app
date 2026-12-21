# Handover (Dec 21, 2026)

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
- Plant pages show origin (WCVP native/introduced, with a *Hide Introduced Plants* filter),
  flowering/fruiting or mushroom season, mushroom features and edibility, and uses
  (`plant_native_status.py`, `plant_phenology.py`, `fungus_traits.py`, `plant_uses.py` →
  `plant_trait`).
- Photo ID: BioCLIP 2 model compiled at build time from `MLModels/`; searches animals and
  plants; "No Clear Match" below cosine 0.79 and top 30 %. After a catalog rebuild, sync the
  embedding tables: `bioclip/add_embeddings.py <catalog> <table> --sync`.
- Sounds: `inat_sounds.py fetch --missing` fetches only species missing from the committed list.
- Device testing: iPhone "iPhone1" (UDID `00008150-00041D303CF0401C`). Photo-ID self-test:
  launch with `-PhotoIDSelfTest -PhotoIDFolder <folder in Documents>` (see
  `PhotoIdentificationSelfTest.swift`); don't use the phone while it runs.
- Push over HTTPS with the `gh` credentials.

## Open, small
- Endemism of some seabirds came from mirrored polar shapes (Wandering Albatross was
  "endemic to Chile"); `antarctica_taxa.py` cleared the ones it added to Antarctica, others
  may remain.
- Maps that lost their main piece upstream (`update_ranges.py` explains) are only dropped
  when they also reach a pole; others, e.g. without Europe, may still be drawn.
- App is ~740 MB (TODO.md → App size).
