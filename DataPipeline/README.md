# Data pipeline

`build_database.py` builds `AnimalGuide/Resources/AnimalGuide.sqlite`, the offline catalog
that the app bundles.

```sh
cd DataPipeline
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python3 build_database.py                      # all animal groups (~2 GB of downloads)
python3 build_database.py --groups Mammalia,Aves,Reptilia,Amphibia   # vertebrates only
```

Downloads are cached in `DataPipeline/.cache/`, which git ignores. With all animal groups on
4 cores, a full run takes about 15 minutes once the files are downloaded.

## Plants & Fungi

The app's plant side has its own catalog, built by the same script:

```sh
python3 build_database.py --kingdom plants          # PlantGuide.sqlite, PlantRanges.sqlite, PlantNames.sqlite
python3 build_links.py --database ../AnimalGuide/Resources/PlantGuide.sqlite --links plant_taxon_links.csv.gz
python3 vernacular_names.py ../AnimalGuide/Resources/PlantGuide.sqlite
python3 plant_growth_forms.py ../AnimalGuide/Resources/PlantGuide.sqlite   # WCVP life forms -> taxon.growth_form
python3 plant_native_status.py ../AnimalGuide/Resources/PlantGuide.sqlite  # WCVP distributions -> region_taxon.introduced
python3 griis.py ../AnimalGuide/Resources/PlantGuide.sqlite                # GRIIS invasive plants (after the line above)
python3 fungus_traits.py ../AnimalGuide/Resources/PlantGuide.sqlite        # Wikipedia mycomorphbox -> plant_trait
python3 plant_uses.py ../AnimalGuide/Resources/PlantGuide.sqlite           # Wikidata products -> plant_trait.uses
python3 plant_phenology.py ../AnimalGuide/Resources/PlantGuide.sqlite      # iNaturalist months -> plant_trait seasons
```

The last four fill the plant facts on a plant's page (see each script's docstring):
`region_taxon.introduced` (0 native, 1 introduced, NULL unknown; vascular plants only, used by
*Hide Introduced Plants* and "Native to …") and the `plant_trait` table (`plant_traits.py`):
flowering and fruiting months (species with ≥ 2,000 observations; fungi: months they are
observed), mushroom features and edibility from the mycomorphbox, and uses from Wikidata.
Each script only rewrites its own columns. Wikipedia and iNaturalist answers are cached in
`.cache/wikipedia_raw/` and `.cache/phenology/`; `--fetch-only` / `--cached-only` let a long
fetch run while the catalog is written from what is cached.

It reads the `Plantae` and `Fungi` range collections, keeps taxa of those two kingdoms and
fetches per-country observation counts below Plantae (47126) and Fungi (47170), cached in
`.cache/inat_species_counts_<taxon id>/`. `iconic_group` holds six groups instead of the
range collection: `FloweringPlants` (Magnoliopsida, Liliopsida), `Conifers` (Pinopsida and the
other gymnosperm classes), `Ferns` (Polypodiopsida, Lycopodiopsida), `Mosses` (mosses,
liverworts, hornworts), `Lichens` (the lichen-forming fungal classes and orders, see
`LICHEN_CLASSES`) and `Fungi`. Algae (green and red algae, charophytes) are left out. There is
no domestic list or recordings for plants yet.

## Steps

1. **Range maps.** The script reads
   `https://inaturalist-open-data.s3.us-east-1.amazonaws.com/geomodel/geopackages/latest/metadata.json`,
   the index behind https://www.inaturalist.org/pages/range_maps, and downloads the animal
   collections: `Mammalia`, `Aves`, `Reptilia`, `Amphibia`, `Actinopterygii`, `Insecta`,
   `Arachnida`, `Mollusca` and `OtherAnimalia`. A collection with one archive is a single
   file, `iNaturalist_geomodel_<Group>.gpkg`. A larger collection is split into
   `iNaturalist_geomodel_<Group>_<1..n>.gpkg`. Each feature is a taxon's MultiPolygon range,
   with `taxon_id`, `name`, `rank`, `iconic_taxon_name` and `geomodel_version`.
2. **Regions.** Countries come from Natural Earth admin-0 (1:10m), simplified to 0.01°.
   Territories that share an ISO code are merged.
3. **Overlap.** Each range is intersected with the countries using an STRtree, in
   parallel, and the overlap with each country is measured in km² (latitude-corrected).
   The range maps are made of H3 cells of about 1,770 km², so ranges spill a few cells
   over borders. A taxon counts as present in a country when any of these holds:
   - the range covers at least `--min-country-share` of the country (default 2 %),
   - the overlap is at least `--min-area-km2` (default 25,000 km²), so species in one
     corner of a very large country (2 % of Russia is ~340,000 km²) are not lost, or
   - the country holds at least `--min-range-share` of the range's land area (default
     25 %), so species with small ranges are always kept in their main country.

   Tiny countries need no special case: 2 % of Monaco is a fraction of a km², so any real
   overlap counts. Mostly-marine ranges (less than `--marine-land-share`, default 25 %, on
   land) only touch coastlines, so they count in every country they touch. The log
   reports how many spill-overs were dropped. Trade-off: real but small populations at the
   edge of a large country can drop out (e.g. snow leopards in the Russian Altai).

   About 200 range maps (0.3 %) wrap all the way around the globe: polar seals and
   penguins, the polar bear, whales, and cosmopolitan species such as the house cat,
   house mouse, cattle and feral pigeon. The GeoPackages store them cut at the
   antimeridian and closed through a pole. Read naively as flat polygons, they
   overlap each other and cover almost the whole world, oceans included.
   `repair_polar()` rebuilds them. A piece closed through the South Pole means "the zone
   just south of this line is in the range". One closed through the North Pole means
   "the zone just north of it". The range is rebuilt from those zones plus the
   ordinary pieces, and the repaired ranges are listed in the log.
4. **Domestic animals.** `domestic_animals.tsv` lists domestic species (cat, dog, cattle,
   horse, chicken, domestic ducks and geese, feral pigeon …). They skip the range-map
   step and are added at the end by `domestic_taxa.py`, flagged `taxon.domestic`, in the
   countries where they are observed (see below). It also lists wild species whose range maps are inflated by domestic or pet
   populations (Red Junglefowl/chicken, Helmeted Guineafowl, Budgerigar, Canary …), which
   are kept only in their native regions. Edit the file to change either list.
5. **Endemism.** A taxon is endemic to a country, subregion or continent when all the
   countries it lives in (after step 3) lie inside that region, or when the region holds
   at least `--endemic-share` (default 95 %) of the range's land area. The second rule
   catches ranges that spill onto small neighbouring islands, such as Madagascar's lemurs
   onto the Comoros.
6. **Taxonomy.** The script joins `taxa.csv` from the iNaturalist taxonomy DwC-A by taxon
   id and keeps `--ranks` (default `species`). Range maps also exist for genera and higher
   ranks. It adds a vernacular name for each `--languages` code.

   **Common names.** The DwC-A lists each taxon's vernacular names in the order they
   were added and does not mark the preferred one. For Suncus etruscus it lists
   "Madagascan Pygmy Shrew" before iNaturalist's preferred "Pygmy White-toothed Shrew",
   and for the African elephant a name meant only for US/AU/NZ users comes first. So the
   script asks the iNaturalist API (`/v1/taxa?id=…&locale=<lang>`, 200 taxa per call,
   about one call per second) for each taxon's `preferred_common_name` in each language.
   The preferred name is used only if the archive lists it for that language (the API
   may fall back to another language); otherwise the archive's first name is used. The
   answers are cached in `.cache/preferred_names_<lang>.json`. The first full run
   takes a while (about 1,000 calls per language); later runs only fetch new taxa.
   Only `--preferred-name-languages` (default `en,de`, the app's UI languages) are looked up;
   other languages keep the archive's first name. `--skip-preferred-names` skips the API. The same API calls also return each taxon's
   worldwide `observations_count`.

   **Observations per region.** To sort animals by how often they are seen, the script
   finds each country's iNaturalist place (via `/v1/places/nearby` at the country's
   label point) and loads `/v1/observations/species_counts` for animals there (verifiable
   observations). The API returns at most 10,000 species per query, so a place with more
   (two dozen countries for animals, the US, Australia, Brazil … for plants) is fetched per
   child taxon, recursively (US plants: 31,700 species). A place found for two regions goes
   to the one named like it (see "Small states" below). Subregion and continent counts are
   the sums of their countries. The first run makes about 5,000 requests (two to three hours). Results are cached in
   `.cache/inat_country_places.json` and `.cache/inat_species_counts/`.
   `--skip-observations` skips this step.

   **Observed species.** iNaturalist only models range maps for taxa with enough
   observations (about 74,000 animal species). A taxon with at least `--min-observations`
   (default 3) verifiable observations in a country also counts as living there, even
   without a range map. For example, the Rapper Giant Earthworm (*Microchaetus rappi*,
   14 observations) is added to South Africa. Verifiable observations exclude captive
   animals, so zoo animals don't count. This also brings back real edge populations
   dropped by the spill-over rule, such as snow leopards in Russia.
7. **Range shapes.** Each range is simplified in proportion to its size, so small ranges
   keep ~0.02° detail and continental ones are simplified to 0.4°. The shapes are written
   to `AnimalGuide/Resources/AnimalRanges.sqlite` for the in-app range map (about 58 MB,
   works offline).
8. **Aggregation.** Countries are rolled up into UN subregions and continents, using the
   Natural Earth `SUBREGION` and `CONTINENT` fields.

## Ids in other databases (`build_links.py`)

The iNaturalist taxon id is the app's only animal id: the life list, sightings, tags and
every catalog table use it. To add a data source without mixing up animals, join it to
that id, preferably through the source's own species id rather than by name.

Run `python3 build_links.py` after `build_database.py` and before `build_traits.py`. It
asks the [Wikidata query service](https://query.wikidata.org) which items carry each
taxon's iNaturalist id (property P3151), 1,500 taxa per query, and writes:

- `DataPipeline/taxon_links.csv.gz` (committed, not bundled with the app, which doesn't need it): the species' ids in GBIF (P846), NCBI (P685), ITIS (P815), IUCN (P627),
  FishBase (P938), EOL (P830) and Avibase (P2026), its Wikidata item, and its IUCN Red
  List category (P141). When an iNaturalist id is on several items, the one with the most
  ids wins.
- `taxon_wiki`: the Wikipedia article title in each catalog language (en, de, fr, es, it,
  nl, pt). The app loads the full article in the user's language from it, falling back to
  English, then to iNaturalist's Wikipedia link.

`build_traits.py` loads every id from it into `Matcher.ids` and matches FishBase rows by
`SpecCode` before trying the name. A new dataset does the same with
`match(name, source, {"gbif": key})` (any of the id columns). Answers are cached in
`.cache/wikidata/` (`--refresh` asks again). The query service allows about a minute of
query time per minute, so the script pauses as long as each query took; a full run takes
about 1.5 hours. Wikidata is CC0.

## Animal characteristics (`build_traits.py`)

Run `python3 build_traits.py` after `build_database.py` (and `build_links.py`). It reads both SQLite files and
(re)writes the `taxon_trait` table in `AnimalGuide.sqlite`. Downloads are cached in
`.cache/traits/` (about 200 MB). With the Wikipedia cache filled, a run takes about two
minutes. The first Wikipedia pass takes about 1.5 hours.

Dataset rows are matched to catalog species by scientific name. A name with a different
Latin gender ending in the same genus (*-us*/*-a*/*-um* …) also counts if it is unique.
Where several sources have a field, the first in this order wins:

| source | groups | fields |
|--------|--------|--------|
| IUCN Red List via Wikidata (`taxon_links.csv.gz`, CC0) | all on Wikidata | Red List category |
| [AVONET](https://doi.org/10.1111/ele.13898) (eBird, then BirdLife and BirdTree taxonomy; CC BY 4.0) | birds | mass, habitat, open/semi-open/dense habitat (`Habitat.Density`), migration, lifestyle, diet; matched through Avibase ids first |
| [EltonTraits 1.0](https://doi.org/10.1890/13-1917.1) | birds, mammals | foraging strata → lifestyle (for birds after AVONET's primary lifestyle, which says where the bird is seen: [`bird_lifestyle.py`](bird_lifestyle.py)), diet shares → diet, nocturnal / activity |
| [PanTHERIA](https://doi.org/10.1890/08-1494.1) | mammals | mass, head-body length, activity cycle, max. longevity, litter size and litters per year, gestation, sexual maturity, social group size, home range |
| [COMBINE](https://doi.org/10.1002/ecy.3344) (CC BY 4.0) | mammals | life history gaps, group size, hibernation or torpor, weaning age, elevation range (matched by name) |
| [AnAge](https://genomics.senescence.info/species/) (HAGR, CC BY 3.0) | about 4,600 animals | maximum longevity, gestation/incubation, litter/clutch size, female maturity (fills gaps) |
| [Bird nest traits](https://doi.org/10.1038/s41597-023-02837-1) (Chia et al. 2023, CC BY 4.0) | birds | nest type (scrape, platform, cup, dome, hole …) and site, brood parasites, mound builders → `nest`; matched through Avibase ids first |
| [SquamBase 1.0](https://doi.org/10.1111/geb.13812) (Meiri 2024, CC0) | lizards and snakes | maximum total length (else SVL), female mass, substrate → lifestyle, activity, plant-eating diets, egg-laying or live-bearing, brood size and number, female maturity, longevity, home range, elevation |
| [Amniote Life History Database](https://doi.org/10.1890/15-0846R.1) (CC0) | birds, mammals, reptiles | mass, snout-vent length, male and female mass/length, max. longevity, litter/clutch size and number per year, gestation (mammals) or incubation, female maturity |
| [AmphiBIO](https://doi.org/10.1038/sdata.2017.123) (CC BY 4.0) | amphibians | lifestyle, activity, diet, mass, body size, max. longevity, clutch size (mean of min and max), age at maturity, breeding (larvae, direct development or live birth) |
| [Meiri 2018, lizard life history](https://doi.org/10.5061/dryad.55610) (CC0) | lizards | preferred microhabitat → lifestyle, egg-laying or live-bearing, clutch size and clutches per year |
| [FishBase](https://www.fishbase.se) v25.04 via [cboettig/fishbase](https://huggingface.co/datasets/cboettig/fishbase) (CC BY-NC 3.0) | fish | maximum length (and female length), weight, fresh/brackish/salt water, reef, streams/lakes, feeding type, longevity in the wild, depth range, danger (venomous, bites, poisonous to eat) |
| [Dale et al. 2015 plumage scores](https://doi.org/10.5061/dryad.1rp0s) (CC0) | songbirds | male vs female plumage → `sex_looks` (difference ≥ `--plumage-threshold`, default 6 points) |
| [RESOLVE Ecoregions 2017](https://ecoregions.appspot.com) (CC BY 4.0) | all with a range map | biomes |
| English Wikipedia (CC BY-SA 4.0) | vertebrates, and invertebrates with ≥ `--wikipedia-min-observations` (500) observations | colours, patterns, sex differences, wingspan; length for birds and invertebrates |
| [Han et al. 2026, bird plumage colours](https://doi.org/10.5061/dryad.70rxwdc6s) (CC0) | birds matched by exact scientific name | fills gaps in colours using published illustration measurements |
| [LepTraits 1.0](https://doi.org/10.6084/m9.figshare.19874602.v1) (CC0) | butterflies matched by exact scientific name | fills gaps in wingspan |
| [AnimalTraits](https://doi.org/10.5281/zenodo.6468938) (CC0) | animals matched by exact scientific name | published body masses for species without a body measurement |
| [Gossner et al. 2015](https://doi.org/10.5061/dryad.53ds2) (CC0) | beetles, true bugs, grasshoppers and spiders | mean body length across males and females |
| [OdonTraits Europe](https://doi.org/10.5281/zenodo.17248815) (CC BY 4.0) | dragonflies and damselflies | adult body length and male colours |
| [TetrapodTraits](https://doi.org/10.5281/zenodo.10530618) (CC BY 4.0) | birds, mammals, reptiles and amphibians | documented day/night activity and microhabitat |
| [EuPollTrait](https://doi.org/10.5281/zenodo.18032357) (CC BY 4.0) | European bees and hoverflies | adult habitat, larval diet, and hoverfly body length |
| [World Spider Trait Database contribution on subterranean spiders](https://doi.org/10.6084/m9.figshare.16574255.v4) (CC BY 4.0) | European and Macaronesian spiders | body length and underground lifestyle for obligate subterranean species |
| [TraitCH 2.0](https://doi.org/10.5281/zenodo.15063844) (CC BY 4.0) | European spiders | body length, time of day, moisture and light preferences from the raw table |
| [Lavaniegos-Puebla et al. 2024](https://doi.org/10.5061/dryad.wh70rxwx2) (CC0) | birds | parental care shown under Raising Young |

- **Sex differences.** Male/female mass (or length) ratios of at least `--size-ratio`
  (1.15) give `male_larger` / `female_larger`. Plumage scores come next. Wikipedia
  phrases such as "sexually dimorphic", "the sexes are alike" or "males are larger" are
  used only where no dataset has the field.
- **Birth.** Birds lay eggs, as do reptiles with an incubation time and the monotremes;
  other mammals give birth. Amphibians and lizards take it from AmphiBIO and Meiri 2018.
- **Lifespans** are maximum recorded ages, often from zoos, so typical wild lifespans
  are shorter. The app shows them as "up to".
- **Biomes.** The ecoregions are rasterized to 0.1° cells, and the 14 biomes plus "rock
  and ice" are kept. Each range from `AnimalRanges.sqlite` is sampled on that grid
  (area-weighted by latitude), and the share of each biome is stored when it is at
  least 3 %. Range cells along coasts reach into the sea, so the sea is dropped unless it
  covers at least half of the range; ranges clipped to land by
  [`clip_ranges.py`](#land-species-clipped-to-land-clip_rangespy) never get sea (what is
  left at sea is the coastal strip). After clipping, `python3 build_traits.py --biomes-only`
  re-measures just the biomes. Animals that never leave the water (fish, whales,
  marine invertebrates; not water birds, turtles or frogs) get only water biomes
  ([`aquatic_biomes.py`](aquatic_biomes.py), the last step of `build_traits.py`): a marine
  range keeps sea and mangroves, scaled to 100 % (a reef fish's range reaching over the
  shore no longer adds "tropical forest"), and a freshwater range, which covers the land its
  rivers run through, gets the waters the animal lives in instead: `river` and/or `lake`
  from FishBase (Stream, Lakes), else `freshwater`. Those are split evenly and shown without
  a percentage. Where the habitat data says fresh or salt water only, it decides over the
  range map (a carp's map is mostly sea). To apply it to an existing catalog:
  `python3 DataPipeline/aquatic_biomes.py AnimalGuide/Resources/AnimalGuide.sqlite`.
  The same step removes the range maps of freshwater-only animals (habitat data) whose map
  is at least half sea; iNaturalist's carp map, for example, is 96 % open Pacific and misses
  Europe, Asia and North America. They then count as animals without a range map.
- **Wikipedia.** The script looks up the article under the scientific name (following
  redirects, 50 pages per request, one request at a time). It keeps the article only if
  its taxobox names that species, so a redirect to a genus page is skipped. Then it reads
  the *Description* / *Appearance* / *Plumage* … sections, or the lead if there are none.
  Colours are counted from lowercase colour words (*rufous* → orange, *olive* → green …).
  Capitalised names ("Red List", "Black Sea") and linked text (other species) are skipped.
  Colours of the eyes, bill and legs count less. Up to four colours with at least a third
  of the top colour's weight are kept. Pattern words (spotted, striped, barred, mottled,
  iridescent) need two mentions. Answers are cached in `.cache/traits/wikipedia_descriptions.jsonl`.
  `--skip-wikipedia` leaves these fields out.
- **Bird plumage.** `bird_plumage.csv.gz` contains compact tags derived from the Dryad
  measurements. Labels use the eight published colour names and require at least
  10% of the sampled pixels in an adult illustration or one of unspecified age.
  Colours from either sex or any adult morph can qualify. White requires at least
  30% because the near-white cluster can include background. Finder treats a selected
  colour missing from these illustration tags as unknown. Animal pages additionally
  show separate palettes when the male and female palettes differ, and for named
  morphs or seasonal plumages when the source specifies them.
  Use these commands from the repository root to regenerate the compact source from
  Dryad's `Data_S1.zip` and update the catalog without a full traits rebuild.

  ```sh
  python3 DataPipeline/bird_plumage.py prepare /path/to/Data_S1.zip
  python3 DataPipeline/bird_plumage.py apply AnimalGuide/Resources/AnimalGuide.sqlite
  ```

- **Butterfly wingspan.** `leptraits_wingspans.csv.gz` summarizes original adult
  wingspan measurements in centimeters from the Figshare release. The script takes
  a median per publication and a median across publications. It accepts measurements
  from 0.5 to 30 cm and skips species whose only two publication estimates differ
  by more than a factor of two. The import fills missing measurements. The size
  filter uses insect wingspan when body length and weight are unavailable, with
  size boundaries at 1.5, 3, 6 and 12 cm. Finder keeps those insects as possible
  matches if they fall outside the chosen sizes. Run these commands from the
  repository root to update an existing catalog.

  ```sh
  python3 DataPipeline/leptraits.py prepare /path/to/LepTraits.zip
  python3 DataPipeline/leptraits.py apply AnimalGuide/Resources/AnimalGuide.sqlite
  ```

- **Additional trait sources.** `supplemental_traits/` contains compact, normalized
  rows matched by exact scientific name. These imports fill empty fields. Finder
  keeps colour mismatches as possible matches for animals whose only colour data
  describe males. TetrapodTraits contributes documented, non-imputed values from
  activity and microhabitat sources outside the IUCN data. EuPollTrait reads length
  ranges from the original workbook and stores their midpoints. Its habitat flags
  are mapped to the app's existing choices. The raw TraitCH spider table draws on
  the World Spider Trait Database, Gossner et al. 2015, Logghe et al. 2025, and
  Mammola et al. 2022. Moisture and light preferences are shown on the animal page.
  The bird parental-care import uses all 5,438 source rows. Existing care values
  take precedence, including cooperative care from Co-BreeD.
  Gossner et al. contribute mean arthropod body lengths in millimeters. The
  [archived data frame](https://github.com/EcologicalTraitData/traitdataform/blob/a1a0b4656a404bddcd229ee2d42d430908be9d94/data/arthropodtraits.rda)
  can be exported as a tab-separated table with R. AnimalTraits contributes
  body masses from the median of study estimates. The bird and mammal scales
  use these masses for filtering. Other groups show the mass on the animal page.

  ```sh
  python3 DataPipeline/supplemental_traits.py prepare odontraits /path/to/imago.csv
  python3 DataPipeline/supplemental_traits.py prepare tetrapodtraits /path/to/TetrapodTraits_1.0.0.csv
  python3 DataPipeline/supplemental_traits.py prepare eupolltrait /path/to/pollinator_traits_bees_hoverflies_repository.zip
  python3 DataPipeline/supplemental_traits.py prepare spidertraits /path/to/Database_Mammola_et_al_2022_Figshare_V4.csv
  python3 DataPipeline/supplemental_traits.py prepare traitch_spiders /path/to/raw_traits/s2z_raw_traits_spiders.txt
  python3 DataPipeline/supplemental_traits.py prepare bird_parental_care /path/to/GeneralDataFrame.csv
  python3 DataPipeline/supplemental_traits.py prepare gossner_arthropods /path/to/ArthropodSpeciesTraits.txt
  python3 DataPipeline/supplemental_traits.py prepare animaltraits /path/to/observations.csv
  python3 DataPipeline/supplemental_traits.py apply AnimalGuide/Resources/AnimalGuide.sqlite
  ```

Licence note: FishBase data is CC BY-NC. Before the app earns money (including in-app
purchases), drop `load_fishbase` or get permission from FishBase. See
[`DATA_LICENSES.md`](../DATA_LICENSES.md) for every source.

## Names in more languages (`vernacular_names.py`)

`build_database.py` keeps the app's catalog languages. Run
`python3 DataPipeline/vernacular_names.py AnimalGuide/Resources/AnimalGuide.sqlite` after it
and `build_links.py` to add:

- every other language of the iNaturalist taxonomy archive (about 70: Thai, Japanese,
  Swahili, Zulu …), the archive's first name per taxon. Files tagged `und` are mapped by
  file name (`VernacularNames-zulu.csv` → `zu`); codes, dialects and lexicons are skipped.
  Chinese is stored by script, `zh-Hans` and `zh-Hant`. The app shows the name in the
  languages of the country being browsed under the title, and all of them behind the
  translate button.
- names iNaturalist lacks, from Wikidata (CC0): for classes, orders and families in every
  language (German "Laternenträger" for Fulgoridae), and for species in German. A taxon
  common name (P1843) wins over the item label, which wins over the Wikipedia article title;
  labels and titles that only repeat the scientific name are skipped. Missing English names
  of higher taxa go into `higher_taxon.common_name`.
- German names of classes, orders and families that neither iNaturalist nor Wikidata has,
  from German Wikipedia taxoboxes: many families have no German article, but their
  species' taxoboxes name them (`Taxon3_Name = Echte Laternenträger`,
  `Taxon3_WissName = Fulgoridae`). The top five search results for the scientific name are
  read, one request per second, and the most common name wins. Cached in
  `.cache/dewiki_taxobox/`.

Answers are cached in `.cache/wikidata/names/`; the archive is read from
`.cache/inaturalist-taxonomy.dwca.zip`.

## Recordings (`inat_sounds.py`)

The catalog lists each species' Creative Commons recordings on iNaturalist, so the app
shows the Animal Sounds section without asking the API and downloads a region's audio files
directly. The audio itself is not bundled.

```sh
python3 DataPipeline/inat_sounds.py fetch AnimalGuide/Resources/AnimalGuide.sqlite   # about an hour
python3 DataPipeline/inat_sounds.py apply AnimalGuide/Resources/AnimalGuide.sqlite
```

After a catalog rebuild, `fetch --missing` keeps the committed list and fetches only the
species missing from it (new ids from taxonomy splits and renames), in a few minutes.
A plain `fetch` refreshes every species.

`fetch` reads `/v1/observations/species_counts` (verifiable observations with a CC
recording, all CC licences including NC and ND) for all animals, then keeps up to
`--limit` (20) recordings per catalog species:

- species with fewer observations than that are packed into requests of about 200
  observations each and keep every recording;
- the others get one request each for their most faved research-grade observations
  (`order_by=votes`), topped up from "needs ID" observations when there are too few.

Observation requests use `/v2/observations` with a field list, about 1 % of the v1 response
size, at one request per second. Answers are cached in `.cache/sounds/`, so a stopped run
resumes. The result is `DataPipeline/taxon_sounds.csv.gz` (committed, so `apply` needs no
network). Each recording is checked again for a CC licence, an attribution and an HTTPS
file URL. `apply` writes `taxon_sound` (URLs relative to
`https://static.inaturalist.org/sounds/`) and `taxon_sound_count` (all such observations of
the species on iNaturalist, so the app can link to more) to `AnimalSounds.sqlite`.

## Companion files

GitHub refuses files over 100 MB, so tables the app only reads by key are kept out of
`AnimalGuide.sqlite`: `vernacular_name` is in `AnimalNames.sqlite` and the recording tables
are in `AnimalSounds.sqlite` (`companions.py` moves them). The app ATTACHes both to the
catalog connection, so queries name those tables as if they were in the catalog.
`vernacular_names.py` copies `vernacular_name` back into the catalog while it works and
moves it out again at the end.

## Facts read from Wikipedia (`wikipedia_facts.py`)

Insects, spiders and molluscs have almost no trait datasets. `wikipedia_facts/`
(committed) holds facts an AI reader took from each animal's English Wikipedia article,
with an exact quote as evidence for every value, plus up to four short notes in English
and German ("Did You Know?" in the app). The fields, codes and rules are in
[`WIKIPEDIA_FACTS.md`](WIKIPEDIA_FACTS.md). `wikipedia_facts.py prepare` picks the next
animals and downloads their articles, readers fill one batch each, and
`wikipedia_facts.py merge` checks the records (codes, ranges, quotes really in the
article) before adding them. `build_traits.py` loads them after all datasets, so a
dataset value always wins, and writes the notes to `taxon_note`.

## Schema

| table             | columns |
|-------------------|---------|
| `meta`            | `key`, `value`: `geomodel_version`, `built_at`, `groups`, `languages`, `taxa`, `regions` |
| `taxon`           | `id` (iNaturalist taxon id), `scientific_name`, `common_name` (English), `rank`, `iconic_group`, `phylum`, `class`, `order`, `family`, `genus`, `region_count` (countries), `observation_count` (iNaturalist observations worldwide), `endemic_country`, `endemic_subregion`, `endemic_continent` (region ids or NULL) |
| `higher_taxon`    | `id` (iNaturalist taxon id), `rank` (`class`/`order`/`family`), `scientific_name`, `common_name` (English) — the classes, orders and families used by the taxa, for browsing |
| `vernacular_name` | `taxon_id`, `language`, `name` (non-English names, for taxa and higher taxa; `zh-Hans`/`zh-Hant` for Chinese; more languages and Wikidata gaps from `vernacular_names.py`) — in `AnimalNames.sqlite` |
| `region`          | `key` (integer), `id` (`country:KE`, `subregion:eastern-africa`, `continent:africa`), `kind`, `name`, `iso_code`, `continent`, `subregion`, `parent_id`, `label_lat`, `label_lon`, `taxon_count` |
| `region_taxon`    | `region_key`, `taxon_id` (indexed both ways), `observation_count` (iNaturalist observations in that region) |
| `taxon_trait`     | `taxon_id`, `mass_g`, `length_cm`, `length_kind` (`total`/`body`/`svl`/`standard`/`fork`), `wingspan_cm`, `sex_size` (`male_larger`/`female_larger`/`similar`), `sex_looks` (`different`/`similar`), comma lists `colors`, `patterns`, `habitats`, `lifestyle`, `activity`, `diet`, `migration` (1–3), `biomes` (`savanna:62,desert:20`), `lifespan_y`, `young`, `broods_per_year`, `gestation_d`, `incubation_d`, `maturity_d`, `group_size`, `home_range_km2`, `birth` (`eggs`/`live`/`larvae`), `depth_min_m`, `depth_max_m`, `danger` (`venomous`/`bites`/`poisonous`), `iucn_status` (`LC` … `EX`, `DD`), `weaning_d`, `hibernates` (0/1), `elevation_min_m`, `elevation_max_m`, `openness` (`dense`/`semi_open`/`open`), `nest` (`parasite`, `mound`, or nest types then sites), `sources` — written by `build_traits.py` |
| `taxon_note`      | `taxon_id`, `language` (`en`/`de`), `position`, `kind` (`sexes`/`defence`/`behaviour`/`notable`), `text` — in `AnimalNotes.sqlite`, written by `build_traits.py` from `wikipedia_facts/` |
| `taxon_plumage`   | `taxon_id`, `position`, `sex` (`male`/`female`/NULL), `morph` (source label or NULL), comma-separated `colors` — illustration palettes read for individual animal pages |
| `taxon_wiki`      | `taxon_id`, `language`, `title` (Wikipedia article title) — written by `build_links.py` |
| `taxon_sound`     | `taxon_id`, `position`, `sound_id`, `observation_id`, `url` (relative to `https://static.inaturalist.org/sounds/` unless absolute), `license`, `attribution` — in `AnimalSounds.sqlite`, written by `inat_sounds.py` |
| `taxon_sound_count` | `taxon_id`, `observations` (iNaturalist observations with a CC recording) — in `AnimalSounds.sqlite`, written by `inat_sounds.py` |

`AnimalRanges.sqlite` holds `meta` (`quantum`, ...) and `taxon_range(taxon_id, min_lon,
min_lat, max_lon, max_lat, shape)`. `shape` is raw DEFLATE (what Apple's
`NSData.decompressed(using: .zlib)` reads) of zigzag varints: polygon count; per polygon
the ring count (exterior first, then holes); per ring the point count followed by
(lon, lat) deltas in `quantum` degree units, continuing across rings.

## Photo identification (`bioclip/`)

The Identify Photo flow runs the BioCLIP 2 image encoder (MIT, ViT-L/14) on the device
and compares the photo with one text embedding per species. Needs a Python venv with
`torch`, `open_clip_torch` and `coremltools`.

    cd bioclip
    # 1. Image encoder -> Core ML (int8 weights, ~305 MB), then split into app resources
    python3 convert_coreml.py --out BioCLIP2Image.mlpackage --bits 8 --linear
    # 2. Species embeddings: official TreeOfLife-200M vectors where the name matches,
    #    the rest encoded here (1 template); then PCA 256 + int8 for the app
    python3 make_embeddings.py ../../AnimalGuide/Resources/AnimalGuide.sqlite animals.npz \
        --official txt_emb_bioclip-2.json txt_emb_bioclip-2.npy
    python3 export_table.py animals.npz ../../AnimalGuide/Resources/AnimalEmbeddings.bin \
        --database ../../AnimalGuide/Resources/AnimalGuide.sqlite --dims 256
    # (same with PlantGuide.sqlite -> PlantEmbeddings.bin)
    # 3. Accuracy on research-grade iNaturalist photos
    python3 fetch_eval_set.py ../../AnimalGuide/Resources/AnimalGuide.sqlite eval/animals_all.json
    python3 eval_images.py eval/animals_all.json eval/image_emb.npz --bits 16 108
    python3 eval_accuracy.py eval/animals_all.json eval/image_emb.npz animals.npz \
        --database ../../AnimalGuide/Resources/AnimalGuide.sqlite --places ../.cache/inat_country_places.json

#### Place, season and time of day (`eval_context.py`)

How much the photo's place and time help, on 1,299 random research-grade photos of as many
species (899 animals, 400 plants and fungi; `fetch_context_set.py`), with the photo's own
observation taken out of all counts. Share with the right species first / among the first five:

| | offline | online (counts within 50 km) |
|---|---|---|
| worldwide observation counts (before) | 65.4 % / 85.9 % | 69.7 % / 88.4 % |
| the country's counts | 68.7 % / 88.1 % | 73.8 % / 90.4 % |
| bundled counts around the place (now) | 74.4 % / 89.4 % | 74.1 % / 90.8 % |

- **Weights:** bundled local counts 1.0 offline, 0.5 each for them and the nearby ones online. Without
  local counts (open sea, unvisited places): country 0.4 offline; country 0.1 and nearby 1.0 online. Weights picked on one half of the
  photos did as well on the other half.
- **Time of day doesn't help.** How often each of 976 families is photographed at each hour (372,000
  observations from GBIF), or the catalog's day/night activity, changed the first place of at most 10 photos,
  as many for the worse as for the better: look-alikes are mostly relatives active at the same hours.
- **The months a species is seen (`taxon_season`)** don't help either (at most +0.5 points, within
  chance); the online counts already are those of the photo's month ±1.
- **"No Clear Match"** needs a best probability of 35 % (was 30 %): the online scores are more
  confident, also on 106 ordinary photos without a species to find.

The country comes from bundled outlines (`country_shapes.py` → `CountryShapes.json`), so it is
known offline; they agree with iNaturalist's country for 1,281 of 1,292 photos.

##### Counts around the place (`local_counts.py` → `LocalCounts.bin`)

211 million observations from [iNaturalist's open data](https://github.com/inaturalist/inaturalist-open-data)
in a quadtree of 0.5° to 4° cells; the script describes the format. Compared offline, with 2 or more
observations per species and cell (first / first five):

| | Size | |
|---|---|---|
| fixed 2° cells | 7 MB | 71.9 % / 89.0 % |
| fixed 1° cells | 12 MB | 72.2 % / 89.5 % |
| fixed 0.5° cells | 20 MB | 72.7 % / 89.2 % |
| **0.5° to 4°, split above 50,000 observations** | **17 MB** | **73.6 % / 89.5 %** |
| 0.25° to 16°, split above 100,000 | 16 MB | 73.5 % / 89.2 % |

(Weights fitted on one half of the photos and tested on the other; the table above uses the app's weights.)

    python3 local_counts.py fetch
    python3 local_counts.py build
    cd bioclip
    python3 fetch_context_set.py eval/context
    python3 eval_context.py embed eval/context
    python3 eval_context.py candidates eval/context
    python3 eval_context.py nearby eval/context
    python3 eval_context.py report eval/context

### Range maps from several geomodel versions (`update_ranges.py`)

Every geomodel version loses the antimeridian-crossing piece of some near-global ranges
(house sparrow in 2.35, fly agaric in 2.36, ...). `update_ranges.py` rebuilds
`AnimalRanges.sqlite` / `PlantRanges.sqlite` in place from several versions, picking per
species the version whose shape matches the catalog's per-country observations, and
dropping shapes that are broken in all of them (see the script's docstring):

    python3 update_ranges.py animals ../AnimalGuide/Resources/AnimalGuide.sqlite \
        ../AnimalGuide/Resources/AnimalRanges.sqlite --versions 2.36 2.35 2.34 --cache .cache/ranges
    python3 update_ranges.py plants ../AnimalGuide/Resources/PlantGuide.sqlite \
        ../AnimalGuide/Resources/PlantRanges.sqlite --versions 2.36 2.35 2.34 --cache .cache/ranges

Run it after `build_database.py` (about 4 GB of GeoPackages per version).

### Land species clipped to land (`clip_ranges.py`)

The geomodel's H3 cells (~1,770 km²) of widespread land animals cover a lot of open sea:
the house mouse's map was 71 % sea, and about 2,400 land mammals, reptiles, amphibians,
insects and arachnids had 30 % or more. `clip_ranges.py` cuts the ranges of land species
to the Natural Earth land (the country polygons; the big lakes are inside them) plus a
20 km coastal strip (`--buffer-km`, about one H3 cell: coastal cells, beaches, estuaries,
mangroves and islets too small for the 1:10m coastline stay in). Marine and coastal taxa
stay as they are: groups other than mammals, birds, reptiles, amphibians, insects and
arachnids (except land snails, millipedes, centipedes, springtails and earthworms), taxa
with a sea or reef habitat (shore animals with only a "coast" habitat are clipped: the strip keeps the shore), and marine groups such as whales, seals, sea turtles,
sea snakes, seabirds, waders and waterfowl, and seagrasses (`MARINE_TAXA`). For animals the
Antarctic continent is cut as well: ranges closed through the South Pole covered it.
Clipped shapes keep small islands, and their coastlines are simplified by less than the
strip, so a coastal town stays in the range. Shapes keep their format; the app needs no
change. Run it after `update_ranges.py` and before the biomes are measured:

    python3 clip_ranges.py animals ../AnimalGuide/Resources/AnimalGuide.sqlite \
        ../AnimalGuide/Resources/AnimalRanges.sqlite --cache .cache
    python3 clip_ranges.py plants ../AnimalGuide/Resources/PlantGuide.sqlite \
        ../AnimalGuide/Resources/PlantRanges.sqlite --cache .cache
    python3 build_traits.py --biomes-only

The country lists (`region_taxon`) are not recomputed: they came from the unclipped shapes
and observations, and clipping only removes sea.

### Antarctica (`antarctica_taxa.py`)

Antarctica has no iNaturalist place, so the per-country observation step never covered it,
and the range maps alone had listed Arctic seabirds, seals and house flies there (shapes
closed through a pole). `antarctica_taxa.py` makes the Antarctica rows of `region_taxon`
(country AQ, its subregion and continent) the species with at least 3 verifiable
iNaturalist observations south of 60° S, for animals 92 species: penguins, Antarctic seals
and whales, petrels and albatrosses, krill and the shallow-water sea floor. Run it after
`build_database.py`, `domestic_taxa.py`, `update_ranges.py` and `clip_ranges.py`, then
`build_traits.py --biomes-only`.

With `--ranges` the maps follow: the geomodel mirrors polar species (in 2.34-2.36 alike), so
the Northern Fulmar, Ivory Gull, Harp Seal and over a thousand plants were drawn in
Antarctica, and penguins, Antarctic seals and New Zealand plants in the Arctic. Every map
of a species that does not live in Antarctica loses what lies south of 60° S, and species
with ≥ 90 % of their observations in southern-hemisphere countries lose what lies north of
60° N. A map that then no longer reaches the countries of 30 % of the species' observations
is dropped (the app shows the country list): Northern Fulmar, Greylag Goose, Cape Petrel and
about 30 plants whose maps had already lost their main piece (Laurus nobilis without the
Mediterranean).

    python3 antarctica_taxa.py ../AnimalGuide/Resources/AnimalGuide.sqlite \
        --ranges ../AnimalGuide/Resources/AnimalRanges.sqlite
    python3 antarctica_taxa.py ../AnimalGuide/Resources/PlantGuide.sqlite \
        --ranges ../AnimalGuide/Resources/PlantRanges.sqlite

### Broken maps (`check_ranges.py`)

Some geomodel maps lost their main piece upstream: Common Sandpiper's is a few coastal
patches with no Europe, Siberia or Africa, bay laurel's has no Mediterranean. Older geomodel
versions have the same holes, and the complete maps on iNaturalist's taxon pages are
user-uploaded attachments (often from BirdLife or IUCN) without a licence of their own.
`check_ranges.py` drops a map when the countries it reaches (within 1.5°) hold less than
30 % of the species' observations (species with ≥ 20 observations); the app then shows the
country list. Run it after `antarctica_taxa.py --ranges`, then `build_traits.py --biomes-only`
(it clears the biomes measured on the dropped maps). `--dry-run` lists them.

    python3 check_ranges.py ../AnimalGuide/Resources/AnimalGuide.sqlite ../AnimalGuide/Resources/AnimalRanges.sqlite
    python3 check_ranges.py ../AnimalGuide/Resources/PlantGuide.sqlite ../AnimalGuide/Resources/PlantRanges.sqlite

### Small states and shared iNaturalist places

The country places come from iNaturalist's place lookup at each country's label point. In a
small state that finds the neighbour around it (Vatican City and San Marino found Italy,
Monaco France, Macau China) and in disputed or uninhabited areas their country (Southern
Patagonian Ice Field: Argentina, Serranilla Bank: Colombia), so they got the neighbour's
whole observed species list, and subregion sums counted it twice. `build_database.py` now
gives each place to the region named like it and looks the others up by their own name
(Monaco, San Marino, Vatican City, Macau, Somaliland, Guantanamo Bay Naval Base, Bir Tawil)
or leaves them without one (range maps only). Akrotiri and Dhekelia still share one place.
`repair_country_places.py` applied the fix to the catalogs without a rebuild (Vatican City
10,494 → 5,566 animals, Serranilla Bank 9,673 → 619); after it run `domestic_taxa.py` on
the animal catalog and `plant_native_status.py` on the plant catalog.

### Introduced and invasive species (`griis.py`)

GRIIS, the Global Register of Introduced and Invasive Species (IUCN SSC Invasive Species
Specialist Group), publishes one checklist of alien species per country on GBIF (292 lists,
CC BY 4.0, three CC0). `griis.py` writes `region_taxon.introduced`: 0 native, 1 introduced,
2 invasive. Animals had no status: about 9,600 country rows become introduced and 3,100
invasive (US 1,800, France 540; house sparrow, starling and harlequin ladybird in the US, grey
squirrel in Britain, cane toad and red fox in Australia), the rest stay NULL. Plants keep
WCVP's native/introduced, and GRIIS marks 8,500 introduced rows invasive (kudzu and
tree-of-heaven in the US, Himalayan balsam in Britain). Lists of part of a country (Hawaii,
the Canaries, Galápagos) count only where the country has no national list, since their
country code is the country's: the cardinal is introduced on Hawaii but native on the
mainland. Run it at the end, after `domestic_taxa.py` (animals) or `plant_native_status.py`
(plants).

    python3 griis.py ../AnimalGuide/Resources/AnimalGuide.sqlite
    python3 griis.py ../AnimalGuide/Resources/PlantGuide.sqlite

### Aquatic animals from WoRMS (`worms.py`)

Habitat (sea, fresh water, coast) and body length for aquatic species the trait datasets lack,
mostly molluscs, crustaceans, corals, sea urchins and worms (CC BY 4.0). Fills empty fields only.
Run after `build_traits.py`, which rewrites `taxon_trait`.

    python3 worms.py ../AnimalGuide/Resources/AnimalGuide.sqlite

### Animal Sound Archive (`animal_sound_archive.py`)

Recordings from the Tierstimmenarchiv (Museum für Naturkunde Berlin) for species that still have
fewer than 5 recordings. `fetch` reads the archive's GBIF dataset into the committed
`animal_sound_archive.csv.gz`; `apply` appends them with ids below -10^10 and their archive page
in `page_url`. Run `apply` last: `inat_sounds.py apply`, `xeno_canto.py apply`, then this.

    python3 animal_sound_archive.py apply ../AnimalGuide/Resources/AnimalGuide.sqlite

### USDA PLANTS characteristics (`usda_plants.py`)

Flower and fruit colour, mature height, toxicity and leaf retention for about 1,800 North
American plants (public domain, plants.usda.gov), in `plant_trait`. Run after
`plant_traits.py`.

    python3 usda_plants.py ../AnimalGuide/Resources/PlantGuide.sqlite

### Xeno-canto recordings (`xeno_canto.py`)

Birds and frogs with fewer than 5 iNaturalist recordings, and all grasshoppers, crickets and
katydids, get up to 8 Xeno-canto MP3s, read from Xeno-canto's GBIF datasets (no API key; bats
left out: WAV, ultrasonic). `fetch` writes the committed `xeno_canto_sounds.csv.gz`;
`apply` appends them to `taxon_sound` with negative ids (minus the XC number). Run `apply`
after every `inat_sounds.py apply`, which rewrites the table.

    python3 xeno_canto.py fetch ../AnimalGuide/Resources/AnimalGuide.sqlite
    python3 xeno_canto.py apply ../AnimalGuide/Resources/AnimalGuide.sqlite

### Reptile ranges from GARD (`gard_ranges.py`)

The geomodel maps about 3,300 of the catalog's 7,000 reptiles. GARD 1.7 (Global Assessment of
Reptile Distributions, Zenodo 6499637, CC0) has expert maps of all 10,914 land reptiles;
`gard_ranges.py` gives 3,126 catalog reptiles without a map the GARD one (skipping 5 whose
GARD map misses where iNaturalist observes that name, a species split differently) and adds
their countries with build_database's presence rule. Run it after `check_ranges.py`, then
`griis.py` (subregion rows are rebuilt) and `build_traits.py --biomes-only`.

    python3 gard_ranges.py ../AnimalGuide/Resources/AnimalGuide.sqlite ../AnimalGuide/Resources/AnimalRanges.sqlite

### Food web (`globi.py`)

Global Biotic Interactions (GloBI, Zenodo 3950589, CC0) collects species interaction records
from about 450 datasets (diet studies, museum collections, pollination networks, iNaturalist
observation fields). `globi.py` reads its `interactions.parquet` (2.4 GB, 24 million records),
keeps the pairs where both species are in the app (eats/preys on, pollinates/visits flowers
of, has host/parasite of/parasitoid of/pathogen of) and writes `taxon_interaction` into both
catalogs, both directions, the 15 partners with the most records per species and relation:
about 24,000 animals have prey or food plants, 9,500 insects and birds visit known flowers,
20,000 plants have species living on them. Some records are the wrong way round ("red oak has
host oak disco", "dog parasite of flea"); `direction` swaps or drops them by group, and where
a host pair is recorded both ways the direction with more records wins. Run it after both catalogs are built (it takes
seconds once the file is downloaded).

    python3 globi.py ../AnimalGuide/Resources/AnimalGuide.sqlite ../AnimalGuide/Resources/PlantGuide.sqlite

### Animal seasons (`animal_seasons.py`)

The months an animal is seen, from iNaturalist observations per month in its main hemisphere,
divided by its group's observations per month so that observer effort (everything peaks in
May) cancels out: Barn Swallow and Common Swift come out as summer visitors, the Peacock
butterfly with two broods, the Blackbird all year. One request per species with ≥ 1,000
observations (18,000, about five hours), cached; writes `taxon_season`.

    python3 animal_seasons.py ../AnimalGuide/Resources/AnimalGuide.sqlite

### Domestic animals (`domestic_taxa.py`)

Domestic animals (cat, dog, cattle, chicken, feral pigeon … listed in
`domestic_animals.tsv`) are in the catalog with `taxon.domestic = 1`, so lists can filter
them. Their range maps follow people, so `build_database.py` sets them aside and calls
`domestic_taxa.py` at the end: countries come from iNaturalist observations with captive
ones included, there is no range map, and names and Wikipedia titles come from the
iNaturalist API and Wikidata. `build_links.py` and `vernacular_names.py` rebuild the
Wikipedia titles and name variants, and `update_ranges.py` writes maps for every taxon,
so after a full rebuild run it once more at the end (after those three), followed by
`clip_ranges.py` and `build_traits.py --biomes-only`. It also runs on
an existing catalog:

    python3 domestic_taxa.py ../AnimalGuide/Resources/AnimalGuide.sqlite
    cd bioclip && python3 add_embeddings.py ../../AnimalGuide/Resources/AnimalGuide.sqlite \
        ../../AnimalGuide/Resources/AnimalEmbeddings.bin --domestic

After a full rebuild, bring the photo-ID embedding tables in line with the new catalogs
(new ids from taxonomy splits and renames get encoded, removed ones are dropped):

    cd bioclip && python3 add_embeddings.py ../../AnimalGuide/Resources/AnimalGuide.sqlite \
        ../../AnimalGuide/Resources/AnimalEmbeddings.bin --sync
    python3 add_embeddings.py ../../AnimalGuide/Resources/PlantGuide.sqlite \
        ../../AnimalGuide/Resources/PlantEmbeddings.bin --sync

## More sources worth adding

- **Tobias et al. 2016** (CC BY 4.0): territoriality and social bonds of 10,328 birds.
  Download `DataSheet2.xlsx` from the article's supplementary material
  (doi 10.3389/fevo.2016.00074) into `.cache/traits/`.
- **GBIF** occurrences (see the main README) through the `gbif` ids.

Checked and left out because of their licences (see `DATA_LICENSES.md`): the IUCN Red List
API (non-commercial), Animal Diversity Web (CC BY-NC-SA) and the EOL trait export (no
overall licence).

## Licenses

- iNaturalist Open Range Maps: CC BY 4.0, attribution to iNaturalist.
- iNaturalist taxonomy export: see the license in the archive's `eml.xml`.
- Natural Earth: public domain.
