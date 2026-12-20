# Handover: Identify Photo (BioCLIP 2 on device)

For the agent on the Mac with Xcode and the iPhone connected. The cloud sessions have no
Swift toolchain and no device: everything below compiles in CI (`Build` workflow on `main`
also uploads to TestFlight), but **nothing has run on a phone yet**. Your job is to make it
work on the device, measure it, and fix what breaks.

Repo rules still apply (see `CLAUDE.md`): commit straight to `main`, push, check the
`Build` workflow; UI strings go through `Tools/make_xcstrings.py` (German).

## What the feature does

Life List toolbar (camera-viewfinder button, top left) and the top of the Identify tab
open **Identify Photo** (`PhotoIdentifyView`):

1. The user picks a photo (`PhotosPicker`, `preferredItemEncoding: .current` so EXIF stays).
2. `SightingPhotoProcessing.process` reads the date and GPS position; both can be changed
   (date toggle + picker, map picker for the place). Scope: Animals & Plants / Animals / Plants.
3. `PhotoIdentification.identify` runs BioCLIP 2 on the photo, compares it with one text
   embedding per species, and re-ranks with location, commonness and (online) nearby
   iNaturalist observations at that time of year.
4. Up to 10 suggestions with percentage and evidence ("In its range · 23 observations
   nearby at this time of year"). Tapping opens the species page; **+** opens the normal
   sighting editor pre-filled with the photo, date and place (`SightingPrefill`).

Next stage (not started, see the end): an automatic mode that scans the photo library.

## Pieces and files

| Piece | Where |
|---|---|
| Model runner (actor) | `AnimalGuide/Data/SpeciesClassifier.swift` |
| Ranking with place/time | `AnimalGuide/Data/PhotoIdentification.swift` |
| UI, prefill, button | `AnimalGuide/Views/PhotoIdentifyView.swift` |
| Sighting editor prefill | `AnimalGuide/Views/SightingViews.swift` (`prefill:`) |
| Entry points | `AnimalFinderView.swift` (top section when it is the tab), `LifeListView.swift` (toolbar) |
| Model files | `AnimalGuide/Resources/BioCLIP2Image-*` (see below) |
| Species tables | `AnimalGuide/Resources/AnimalEmbeddings.bin`, `PlantEmbeddings.bin` |
| Python pipeline | `DataPipeline/bioclip/` (README section "Photo identification") |

### The model

- BioCLIP 2 (Imageomics, MIT), ViT-L/14 vision tower only, 224×224 RGB in, 768-dim
  L2-normalized embedding out. Mean/std normalization is folded into the model; the input
  is an `ImageType` with scale 1/255.
- Converted with coremltools 9 (`torch.export`), iOS 18 ML program, float16 compute,
  **weights linear int8 per channel** (`convert_coreml.py --bits 8 --linear`), about 305 MB.
  6-bit k-means palettization (228 MB) was measured at −5 points top-1, so it was not used.
- GitHub refuses files over 100 MB, so the `.mlpackage` is shipped in pieces:
  `BioCLIP2Image-Manifest.json`, `BioCLIP2Image-model.mlspec` (the `model.mlmodel`,
  renamed so Xcode doesn't try to compile it), `BioCLIP2Image-weight.bin000…bin003`.
- On first use `SpeciesClassifier.compiledModelURL()` joins them into an `.mlpackage` in
  tmp, calls `MLModel.compileModel(at:)` and moves the `.mlmodelc` to
  Application Support/Models/`BioCLIP2Image-bioclip-2-v1.mlmodelc`. Bump `modelVersion`
  whenever the model files change. `computeUnits = .all`.
- `PhotoIdentifyView` calls `SpeciesClassifier.shared.prepare()` when it appears, so the
  compile happens while the user picks a photo.

### Image preprocessing

`embedding(of:)` uses `MLFeatureValue(cgImage:constraint:options:)` with
`.cropAndScale = centerCrop` (center crop beat squashing in the Python eval). If Vision's
objectness saliency finds a subject covering less than half the image, a square crop
around it is embedded too and the two embeddings are summed and normalized.
**The saliency crop is untested** (no Vision on Linux). Check it on far-away animals; if it
hurts, remove it.

### Species tables

`DataPipeline/bioclip/export_table.py` writes "BCLP" v1: header, float32 PCA projection
768→256, ids, worldwide observation counts, per-row scales, int8 values (layout in the doc
comment of `SpeciesEmbeddingTable`). The app memory-maps it and scores all rows with vDSP
(`vDSP_mmul` on 4096-row chunks).

- Animals: 168,806 species, 46 MB. 134,644 use the official TreeOfLife-200M text
  embeddings (80 templates); the other 34,162 were encoded here with 1 template (cosine
  ~0.95 to the official ones where both exist).
- Plants & fungi: 135,213 species (116,025 official, 19,188 encoded here).

### Ranking (`PhotoIdentification`)

Score in log space, softmax over the top 30:

    100 · cosine
    + 0.5 · log(1 + worldwide observations)                 commonness
    + 0 in range / log 0.3 in country only / log 0.01 outside the country   (needs a place)
    + 0.5 · log(1 + iNat observations within 50 km, month ±1)  online, top 60 only

`PhotoIdentification.weights` (static, `@MainActor`) holds the numbers for tuning.

## Accuracy measured in the cloud

344 research-grade iNaturalist photos of 300 random animal species (`fetch_eval_set.py`),
ranked against all 168,806 animal species, PyTorch on CPU:

| Setup | float32 top-1 / top-5 | 6-bit palettized | int8 linear |
|---|---|---|---|
| Visual only | 61.0 % / 83.7 % | 51.2 % / 72.4 % | 62.2 % / 83.4 % |
| + commonness | 69.2 % / 87.8 % | 59.6 % / 82.0 % | 69.2 % / 87.5 % |
| + country prior | 75.6 % / 92.7 % | 70.3 % / 89.0 % | 75.6 % / 93.0 % |

The nearby-observations prior and the range-map check (finer than country) are not in
this eval; they should only help.

Plants & fungi, 65 photos of 65 random species against all 135,213: int8 visual only
60.0 % / 78.5 %, + commonness 64.6 % / 81.5 %, + country prior 72.3 % / 86.2 %.

## What to do on the device

Do these in order and write the numbers into this file.

1. **Build and run** on the phone from Xcode (Release config for timing). Open Identify
   Photo. First open compiles the model: measure how long (expected: seconds to a minute)
   and check it succeeds. If `MLModel.compileModel` fails, try loading the `.mlpackage`
   directly (it compiles implicitly) and check the joined `weight.bin` size equals the sum
   of the parts.
2. **Correctness of the Core ML model.** Pick a few photos of obvious animals (a house
   sparrow, a domestic cat, a mallard) and check the top suggestion. If everything is
   nonsense: compare one embedding against PyTorch. In the venv:
   `python3 -c` with `common.load_model()` + `encode_images` on the same JPEG and compare
   cosine with a `print` of the first values in `embedding(of:)`. Usual causes: wrong
   channel order (BGR vs RGB), missing 1/255 scale, crop mismatch.
3. **Speed and memory.** Time `embedding(of:)` and `visualMatches` separately (Instruments
   or `ContinuousClock`). Check which compute unit runs it (Core ML performance report in
   Xcode: open the compiled model, Performance tab, on the device). Targets: < 1 s per
   photo after the first, no memory warnings. If the ANE doesn't take it, try
   `computeUnits = .cpuAndNeuralEngine` vs `.cpuAndGPU`. Peak memory with the model
   loaded should stay under ~600 MB.
4. **EXIF.** Pick a photo taken with the iPhone camera: date and place should fill in.
   Then one from WhatsApp (no EXIF): both empty, the user can set them.
5. **Online prior.** With network: evidence shows "observations nearby". In airplane mode
   it must still work (offline score only, no error).
6. **Add sighting.** Tap **+** on a suggestion: the editor shows the photo, date and place;
   saving adds the species to the life list.
7. **Plants.** Switch the scope to Plants; try a dandelion, an oak leaf, a mushroom.
8. **App size.** Check the TestFlight build size. Model (~305 MB) + tables (~85 MB) +
   plant catalog make the app large. If that is a problem, options: download the model
   on demand (Background Assets / On-Demand Resources), or try 6-bit with a smaller
   `--group-size` (8 or 4) and re-measure with `eval_images.py`.

## Device results (2026-12-20, iPhone 17 Pro, iOS 27.2.1, Release build)

Measured with the self-test (`PhotoIdentificationSelfTest.swift`): launch argument
`-PhotoIDSelfTest` runs every JPEG in the app's Documents/PhotoIDTest through the model and
the ranking and prints timings, memory and the top 5 to stdout. File names
`<taxon id>_<label>@<lat>,<lng>.jpg`. To repeat:

    xcrun devicectl device copy to --device <udid> --domain-type appDataContainer \
        --domain-identifier com.mowolf.AnimalGuide --source photos --destination Documents/PhotoIDTest
    xcrun devicectl device process launch --device <udid> --console --terminate-existing \
        com.mowolf.AnimalGuide -- -PhotoIDSelfTest [-PhotoIDRecompile] \
        [-PhotoIDComputeUnits cpuAndGPU] [-PhotoIDNoSubjectCrop YES]

Test set: 39 research-grade iNaturalist photos of 14 well-known species (sparrow, mallard,
cat, red fox, robin, honey bee, monarch, red squirrel, dandelion, oak, fly agaric, daisy,
elephant, lion), with the observation's place, no date. Both catalogs searched.

1. **Compile:** works. Join + compile + load on first use 7.2 s, memory peak ~470 MB.
   After a fresh install the first load also specializes for the Neural Engine (~6–7 s);
   later launches load in 0.1 s. Compiled model in Application Support: another ~300 MB.
2. **Correctness:** the Core ML model is right (no channel/scale problem). Ranked top-1
   31/39, top-5 35/39; visual only top-1 27/39, top-5 31/39. Identical on every compute
   unit, so int8 on the ANE matches CPU.
3. **Speed and memory** (`computeUnits = .all`, runs on the ANE):

   | | load | embedding (median / max) | footprint after 39 photos |
   |---|---|---|---|
   | `.all` | 0.1 s | 0.15 s / 0.19 s (0.085 s without subject crop) | 560 MB |
   | `.cpuAndNeuralEngine` | 6.2 s (first) | 0.16 s / 0.23 s | 560 MB |
   | `.cpuAndGPU` | 1.0 s | 0.19 s / 2.3 s | 290 MB |
   | `.cpuOnly` | 1.2 s | 0.25 s / 0.35 s | 250 MB |

   Scoring all species of both catalogs (`visualMatches`): 0.06–0.10 s. Whole
   `identify` incl. range lookups and the iNaturalist request: 0.5–1.0 s (cat photos up
   to 1.7 s). No memory warnings; 2.8 GB still available. Kept `.all`.
4. **Subject crop:** helps a little (top-1 31 vs 30, visual top-5 31 vs 30 without it),
   costs a second pass on about half the photos. Kept.
5. **App size:** the .app is 704 MB (zipped 494 MB): model 290 MB, AnimalGuide.sqlite
   90 MB, PlantGuide.sqlite 60 MB, range DBs 98 MB, embeddings 79 MB. Plus ~300 MB for the
   compiled model on first use.

Not yet checked (need the UI): EXIF date/place (step 4), airplane mode (step 5), the
**+** prefill and saving (step 6).

### Problems found, and fixed (same day)

- **Domestic animals were missing.** `build_database.py` drops domestic taxa
  (`domestic_animals.tsv`), so *Felis catus* had no embedding and all three cat photos
  came out as white-tailed deer, bobcat or coyote. Now 18 domestic species (cat, dog,
  cattle, zebu, horse, donkey, sheep, goat, pig, camels, llama, guinea pig, ferret,
  silkmoth, ...) are appended to `AnimalEmbeddings.bin` only
  (`DataPipeline/bioclip/add_domestic.py` + `domestic_animals.json`; names in
  `AnimalGuide/Data/DomesticAnimal.swift`, keep both in sync). They stay out of the
  catalog: the result row says "Domestic animal · not in the guide", with no species page
  and no **+**. No location prior; online they get the best nearby count of the
  candidates (captive animals aren't verifiable on iNaturalist, so their own count is ~0).
- **Broken range maps.** Not our encoder: iNaturalist's geomodel GeoPackages lose the
  piece of near-global ranges that crosses the antimeridian (Eurasia + North America),
  leaving only southern and island pieces. Which species are hit changes per version:
  the house sparrow is broken in 2.35 (what the app had) and fine in 2.36; the fly agaric
  the other way round; the common cuckoo, golden chanterelle, white wagtail are broken in
  2.34-2.36. `DataPipeline/update_ranges.py` rebuilds the range files from several
  versions: shapes that reach ±180° are scored against the catalog's per-country
  observation counts and taken from the best version, or dropped when every version is
  broken (the app then uses the country list, as for species without a map). Result:
  animals 66,901 maps (2.36 except 126 from 2.35/2.34; 115 dropped, e.g. cuckoo, white
  wagtail, skylark, polar bear); plants 49,794 (301 from older versions; 231 dropped,
  e.g. chanterelle, harebell, cuckooflower). The animal country lists are still from
  2.35 + observations, the shapes now mostly 2.36.
- Look-alikes as expected: dandelion vs sow-thistles, pedunculate vs sessile oak.

After the fixes (46 photos: the 39 above plus cattle, horses and two cuckoos): ranked
top-1 40/46, top-5 44/46. On the original 39: top-1 35/39 (was 31), top-5 38/39 (was 35);
all three cats right.

## Known risks

- First-launch compile time and its memory peak on older phones.
- Core ML int8 accuracy is only simulated in PyTorch, not measured on the device.
- Saliency crop untested.
- Insects and look-alike species stay hard; never add a sighting without the user's tap.
- The nearby query hits the iNaturalist API once per identification (8 s timeout).

## Next stage: automatic photo scan (not started)

Plan agreed with the owner: "check all Apple-classified animal photos and show matching
suggestions for confirmation".

- PhotoKit (`PHPhotoLibrary` read access, already requested for the "photos of this day"
  feature) + Vision `VNClassifyImageRequest` to pick photos whose labels are animals or
  plants (Apple's taxonomy has labels like `animal`, `bird`, `mammal`, `insect`, `plant`,
  `flower`, `tree`, `mushroom`). Only those go through BioCLIP.
- Run in batches in the background (`BGProcessingTask` for big libraries), store results
  by `PHAsset.localIdentifier` + model version so photos aren't scanned twice.
- A review list: photo, top suggestion, Confirm / pick another / Skip. Confirm creates the
  sighting with the photo, date and place (same as `SightingPrefill`).
- Skip photos already attached to sightings.
