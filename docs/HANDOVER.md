# Handover (Dec 21, 2026)

Read `CLAUDE.md` first (commit to `main`, push, check the `Build` workflow; German strings via
`Tools/make_xcstrings.py`). Open items and ideas live in `TODO.md`; pipeline docs in
`DataPipeline/README.md`.

## State
- Everything is on `main`; `Build` runs the app build plus 74 unit tests
  (`AnimalGuideTests`, Swift Testing; run locally with `xcodebuild test` on an iPhone simulator).
- Catalog rebuilt on iNaturalist geomodel 2.36 (ranges repaired from 2.35/2.34), then land
  ranges clipped to land + 20 km coast (`clip_ranges.py`) and biomes re-measured
  (`build_traits.py --biomes-only`). Rebuild order is in `DataPipeline/README.md`.
- Photo ID: BioCLIP 2 model compiled at build time from `MLModels/`; searches animals and
  plants; "No Clear Match" below cosine 0.79 and top 30 %. After a catalog rebuild, sync the
  embedding tables: `bioclip/add_embeddings.py <catalog> <table> --sync`.
- Sounds: `inat_sounds.py fetch --missing` fetches only species missing from the committed list.
- Device testing: iPhone "iPhone1" (UDID `00008150-00041D303CF0401C`). Photo-ID self-test:
  launch with `-PhotoIDSelfTest -PhotoIDFolder <folder in Documents>` (see
  `PhotoIdentificationSelfTest.swift`); don't use the phone while it runs.

## Open, small
- `region_taxon` still lists Antarctica for some land animals (gyrfalcon, ptarmigan, …) from
  the old pole-closed shapes; maps no longer show it. Drop those rows in the pipeline.
- `clip_ranges.py` leaves taxa with a "coast" habitat unclipped (~117 shore species such as
  stable fly, flying foxes); clipping them with the 20 km strip is probably fine.
- Explore search ignores *Hide Seen* / *Only With Common Names* (TODO.md, review notes).
- App is ~740 MB (TODO.md → App size); ranges grew ~36 MB with the clipping.
- Push sometimes fails with "agent refused operation": the SSH key waits for the user's
  approval on the Mac; retry after they confirm.
