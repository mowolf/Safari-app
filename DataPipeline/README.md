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
   horse, donkey, sheep, goat, camels, llama, guinea pig, ferret, silkmoth …), which are
   removed. It also lists wild species whose range maps are inflated by domestic or pet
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
   observations; the API returns at most the 10,000 most observed species per place).
   Subregion and continent counts are the sums of their countries. The first run makes
   about 2,000 requests (roughly an hour). Results are cached in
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

## Schema

| table             | columns |
|-------------------|---------|
| `meta`            | `key`, `value`: `geomodel_version`, `built_at`, `groups`, `languages`, `taxa`, `regions` |
| `taxon`           | `id` (iNaturalist taxon id), `scientific_name`, `common_name` (English), `rank`, `iconic_group`, `phylum`, `class`, `order`, `family`, `genus`, `region_count` (countries), `observation_count` (iNaturalist observations worldwide), `endemic_country`, `endemic_subregion`, `endemic_continent` (region ids or NULL) |
| `higher_taxon`    | `id` (iNaturalist taxon id), `rank` (`class`/`order`/`family`), `scientific_name`, `common_name` (English) — the classes, orders and families used by the taxa, for browsing |
| `vernacular_name` | `taxon_id`, `language`, `name` (non-English preferred names, for taxa and higher taxa) |
| `region`          | `key` (integer), `id` (`country:KE`, `subregion:eastern-africa`, `continent:africa`), `kind`, `name`, `iso_code`, `continent`, `subregion`, `parent_id`, `label_lat`, `label_lon`, `taxon_count` |
| `region_taxon`    | `region_key`, `taxon_id` (indexed both ways), `observation_count` (iNaturalist observations in that region) |

`AnimalRanges.sqlite` holds `meta` (`quantum`, ...) and `taxon_range(taxon_id, min_lon,
min_lat, max_lon, max_lat, shape)`. `shape` is raw DEFLATE (what Apple's
`NSData.decompressed(using: .zlib)` reads) of zigzag varints: polygon count; per polygon
the ring count (exterior first, then holes); per ring the point count followed by
(lon, lat) deltas in `quantum` degree units, continuing across rings.

## Licenses

- iNaturalist Open Range Maps: CC BY 4.0, attribution to iNaturalist.
- iNaturalist taxonomy export: see the license in the archive's `eml.xml`.
- Natural Earth: public domain.
