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
2. **Regions.** Countries come from Natural Earth admin-0 (1:10m), simplified to 0.05°.
   Territories that share an ISO code are merged.
3. **Overlap.** Each range is intersected with the countries using an STRtree, in
   parallel. A taxon counts as present in a country if any one of these holds:
   - the range covers at least `--min-fraction` of the country (default 5 %),
   - the overlap is at least `--min-area-km2` (default 10,000 km²), or
   - at least `--min-range-share` of the taxon's whole range is inside the country
     (default 25 %). This keeps endemics with small ranges.

   The range maps are built from H3 cells, so they bleed over borders a little. These
   thresholds drop most species that only appear because of that bleed.

   A few range polygons are broken: they wrap around a pole or the antimeridian and cover
   almost the whole globe. Ranges covering more than `--max-range-share` of the globe
   (default 50 %) are skipped and listed in the log. They are mostly cosmopolitan
   domestic animals (cat, cattle, house mouse) and Antarctic seals.
4. **Taxonomy.** The script joins `taxa.csv` from the iNaturalist taxonomy DwC-A by taxon
   id and keeps `--ranks` (default `species`). Range maps also exist for genera and higher
   ranks. It adds the first (preferred) vernacular name for each `--languages` code.
5. **Aggregation.** Countries are rolled up into UN subregions and continents, using the
   Natural Earth `SUBREGION` and `CONTINENT` fields.

## Schema

| table             | columns |
|-------------------|---------|
| `meta`            | `key`, `value`: `geomodel_version`, `built_at`, `groups`, `languages`, `taxa`, `regions` |
| `taxon`           | `id` (iNaturalist taxon id), `scientific_name`, `common_name` (English), `rank`, `iconic_group`, `phylum`, `class`, `order`, `family`, `genus`, `region_count` (countries) |
| `vernacular_name` | `taxon_id`, `language`, `name` (non-English preferred names) |
| `region`          | `key` (integer), `id` (`country:KE`, `subregion:eastern-africa`, `continent:africa`), `kind`, `name`, `iso_code`, `continent`, `subregion`, `parent_id`, `label_lat`, `label_lon`, `taxon_count` |
| `region_taxon`    | `region_key`, `taxon_id` (indexed both ways) |

## Licenses

- iNaturalist Open Range Maps: CC BY 4.0, attribution to iNaturalist.
- iNaturalist taxonomy export: see the license in the archive's `eml.xml`.
- Natural Earth: public domain.
