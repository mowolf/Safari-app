# Wildtome

A native iPhone and iPad app (iOS/iPadOS 27+, SwiftUI + SwiftData; on Apple silicon Macs it runs as
the iPad app) for looking up which animals, plants and
fungi live in a country or region and keeping a single lifetime list of the ones you've seen.

The app was called *Animal Guide* until December 2026. The project, targets, bundle IDs
(`com.mowolf.AnimalGuide`), iCloud container, app group and `animalguide://` links keep the old
name on purpose: changing them would cut existing installs off from their data and shared links.

## Features

- **Choose regions.** Pick one or more of about 250 countries, UN subregions (for example
  *Eastern Africa*) or continents — e.g. Kenya and Tanzania for a combined trip. Their animals
  are merged and observation counts added up. Popular safari countries are listed at the top.
- **Browse the animals of a region.** Explore opens on the animal groups (mammals, birds,
  reptiles, amphibians, fish, insects, arachnids, molluscs, other) and drills down through
  orders and families to species, for example Mammals → Carnivores → Cats → Lion. Levels with
  only one entry are skipped, and small groups list their species directly. Classes, orders
  and families show their common names in the device language. A search bar on every level
  finds animals and groups (searching "cats" finds the Felidae family) inside that level; on
  the start screen it searches the whole region. Species lists can hide seen animals, show
  only animals with common names, and sort by common name, scientific name or taxonomy.
- **Endemic animals.** A toggle on the start screen, also in the filter menu, shows only
  animals that live nowhere else, e.g. lemurs in Madagascar. Endemic animals carry a star
  badge in lists and on their page.
- **Seen with one tap.** Every animal row and card has a button on the right that marks the
  animal as seen; tapped again it offers to add a sighting (now and here, or a chosen date and
  place). Swiping the row marks it seen or takes it off the list.
- **Domestic animals.** Pets and livestock (cat, dog, cattle, chicken …) are in the catalog,
  tagged *Domestic Animal*, in the countries where iNaturalist has observations of them; they
  have no range map. Wild species whose ranges are inflated by domestic populations, such as
  the junglefowl and the guineafowl, are limited to their native ranges.
- **Identify Photo.** Pick a photo and get species suggestions, worked out on the device with
  BioCLIP 2 and weighted by the photo's place and date (range maps, nearby iNaturalist
  observations). It shows *No Clear Match* when nothing fits well, and + adds the sighting
  with the photo, date and place. Suggestions already on the life list are marked, and a
  suggestion can be compared with the photo (photo above, the species' photos below, arrows
  for the next suggestion or similar species). Species
  pages open as their own card; there, and on every page opened from them, the bottom bar is
  *Similar – This Is My Animal – Compare with Photo* (`PhotoIDFlow`). Similar species come from
  the photo's country, whatever the app has selected; for plants they are the closest relatives. The photo picker shows photos of animals first, with tabs
  for plants and for all photos. A photo can also be opened from another app's share sheet
  (*Open in Wildtome*).
- **Animal details.** Each animal page has its range map drawn on Apple Maps (stored in the
  app, so it works offline; tap it to open a full-screen map), the countries in its range,
  a photo and Wikipedia summary loaded from the iNaturalist API, its taxonomy, and a link to
  iNaturalist. Tapping the photo opens it full screen; swipe sideways for the animal's other
  iNaturalist photos (about a dozen, when online).
- **Full Wikipedia articles.** *Read Full Article* opens the animal's whole Wikipedia
  article as text with a contents menu, in the device language when Wikipedia has it, else
  in English. Articles are saved compressed on the device once loaded (and by the offline
  download), so they can be read offline. The article titles per language come from
  Wikidata, so the right article opens in every language.
- **Related and similar animals.** On an animal page, the class, order and family link to
  their animals in the selected regions (with their count), and *Find Similar Animals* opens
  the animal finder filled in with the animal's group, size, colours, pattern, landscapes,
  where it lives and when it is active. This works from the life list too.
- **Animal characteristics.** Animal pages show size (length, wingspan, weight and a
  familiar comparison such as "Pigeon to crow"), differences between males and females,
  main colours and patterns, habitat, where it lives (ground, trees, water, air), when it
  is active, what it eats, migration and the biomes in its range, plus how it lives and
  breeds: lifespan, eggs or young per clutch or litter and how often, pregnancy or
  incubation, sexual maturity, group size and home range, the depth range and danger of
  fish, and the IUCN Red List category. The data comes from
  open trait datasets (AVONET, EltonTraits, PanTHERIA, COMBINE, AnAge, AmphiBIO, FishBase …), range maps
  laid over the RESOLVE biome map, and Wikipedia descriptions.
- **Identify an animal.** *Identify an Animal* on the start screen narrows the selected
  region's animals down by the sighting location (current position or a point on the map,
  matched against each range map), group, size, colours, pattern, landscape, where it was and
  the time of day. Animals whose data confirms every feature come first, ranked by how many
  features match plus a bonus (up to two points) for animals often observed on iNaturalist in
  the region. Animals missing some
  data are listed below as possible matches, so gaps in the data never hide the right
  animal.
- **Life list.** Mark an animal as seen by swiping its row or tapping *Mark as Seen*. There is
  one lifetime list (an animal is either seen or not), with the date you first marked it,
  per-group counts, search and sorting. It is stored on the device with SwiftData.
- **Most observed first.** Animals, orders and families are ordered by how often they are
  observed on iNaturalist in the selected country or region, so elephants, zebras and lions
  come before rarely seen species in Kenya. Species lists can also be sorted by name,
  scientific name or taxonomy.
- **Introduction.** On first launch, a few cards explain the app (regions, identifying an
  animal, the life list, offline use). *Settings → Show Introduction* opens them again.
- **Tags and wishlist.** Any animal, seen or not, can be tagged from its page (*Tags*) or with
  a long press in a list. A *Wishlist* tag always exists (star button on the animal page); more
  tags get their own name, colour and symbol. The life list shows the tags as cards on top, each
  opening its animals with a seen/total progress, search, and the same animal pages (swipe to the
  next animal) as the other lists.
- **Sighting notes and photos.** Each sighting can have notes and up to ten photos from the
  photo library. Photos are scaled to 2048 px and stored with the life list (synced through
  iCloud as CloudKit assets). When the sighting has a date, **Add Photos** shows that day's
  photos from the library first (PhotoKit, since the system picker can't filter by date), with
  **Show All Photos** for the system picker. A photo's GPS position becomes the sighting's
  location; its date fills in a new sighting's date while it is still today.
  The animal page shows your photos, and the life list uses your own photo as the thumbnail.
- **Unidentified sightings.** Tap **Add Sighting** above the Life List tab bar to save a date, place,
  photos and notes offline, with or without choosing an animal. Open **Unidentified
  Sightings** in the life list to identify it later using the bundled catalog. Backups
  include these sightings and their photos.
- **Profile.** The person button in the life list opens a page about you, laid out like an animal page:
  your photos, a scientific name after your favourite group, facts (life list size, habitat, home range,
  active days, time of day, months), a map of your sightings and a not entirely serious description.
- **Home screen widget.** Shows how many animals of the selected region you have seen
  (small, medium and lock screen sizes); the medium size adds photos of the latest animals.
  The app writes the widget's data into a shared App Group container.
- **iCloud sync.** The life list and sightings sync between devices through CloudKit (SwiftData).
  Records, wishlists and tag entries that two devices both added are merged into one.
  *Settings → Life List → iCloud Sync* shows whether sync is on, when it last synced, or its error.
- **iPhone, iPad and Mac.** On iPad (and on Mac) the tabs become a sidebar. Wide windows show
  groups and photo cards in a grid, animal pages in two columns, and photo identification with the photo
  beside its suggestions (`WideLayout.swift`). Drag a photo onto the app to identify it. Shortcuts: ⌘1 Explore,
  ⌘2 Life List, ⌘I Identify Photo, ⇧⌘N Add Sighting, ⌥⌘F Filter by Features, ← and → for the previous and
  next animal of a list. The Mac runs the iPad app ("Designed for iPad", Apple silicon); alternate app
  icons are not available there. On a Mac the photo picker (Identify Photo, sighting photos) also
  has *Open File…*: any image or raw file from the Finder, with its date and position.
- **Batch Classify (Mac tool).** A separate Mac app in `BatchClassify/`: drop many photos (JPEG,
  NEF and other raw files, folders) and it identifies them with the same model and location/date
  weighting, then writes *Common name (Latin name)* into the XMP/IPTC title and description
  (raw files: an XMP sidecar). Names are written automatically above a probability threshold, or
  after a one-photo-at-a-time review. See [`BatchClassify/README.md`](BatchClassify/README.md).
- **Animal sounds.** Species with Creative Commons recordings on iNaturalist get an Animal
  Sounds section: two recordings right away, the rest after "Show More Sounds", each with
  its recorder's credit. The list of recordings (up to 20 per species) is bundled with the
  catalog; only the audio is loaded, and played recordings are saved for offline use. To
  save the first two recordings of each of a region's animals, choose Settings → Offline
  Downloads → a region and turn on **Download Sounds**. The same animal group, endemic, location and most observed
  filters apply to photos and sounds.
- **Offline download.** *Download for Offline Use* on the region overview saves the photos
  and descriptions of all the region's animals (or only the 500 most observed, with or without
  large photos) before a trip. Filters narrow it down to some animal groups (e.g. only fish)
  and/or to the animals whose range map includes a place (current position or a point on the
  map, within about 30 km). *Settings → Download a Region* does the same for any country,
  subregion or continent without changing the region in Explore. Photos already saved are
  skipped, so a stopped download continues where it left off. The catalog, range maps and
  characteristics are always offline.
- **Choose your app icon.** The default home screen icon is a softly shaded vector-style frog;
  *Settings → App Icon* offers 40 simple, softly shaded vector-style animal illustrations. Each is
  exported as opaque 1024 × 1024 artwork with a full-bleed minimal background and
  space around important features. iOS applies the home screen corner mask.
- **English and German.** The interface is translated into German. Common names use
  iNaturalist's preferred name in the device language (en, de, fr, es, it, nl, pt) and fall
  back to English. Country names come from the system locale, and Wikipedia summaries load in
  the device language when available.
- **Local names.** Animal pages show the name in the languages of the country being browsed
  (Thai in Thailand, Swahili in Kenya) under the title; the translate button lists every
  language the catalog has a name in (about 70, from iNaturalist and Wikidata).

### Sorting animal lists

**Taxonomy** groups animals under their animal group, class, order and family using
the catalog's localized names. Browse lists skip headings for ranks already selected
and hide the sort choice within a single family. My List, tags, Explore search and
Finder results use the same headings. In My List, **Country** and **Location** group
each animal by its most recent sighting with the corresponding information. Animals
without that information appear last. The country and map filters use the bundled
species ranges, like Identify, and combine with taxonomy, traits and tags.

### Import observations

Open **Settings → Import Life List** and choose an observation CSV.

- [iNaturalist Export Observations](https://www.inaturalist.org/observations/export): export
  your observations with the default columns. Keep the observation ID, observation date,
  taxon ID and scientific name if you customize the export.
- [My eBird → Download My Data](https://ebird.org/downloadMyData): unzip the download in
  Files and choose `MyEBirdData.csv`. This includes Merlin records present in the eBird export.

Imports work offline and merge into the life list. Reimporting the same observations skips
existing records. Sightings without a matching catalog animal stay in **Unidentified
Sightings**. CSV imports preserve dates, notes and locations provided in the file, but do not
retrieve remote photos or recordings.

## Project layout

```
AnimalGuide.xcodeproj         Xcode project (synchronized folder, no file list to maintain)
AnimalGuide/
  AnimalGuideApp.swift        App entry, SwiftData container (CloudKit sync)
  Models/                     Animal, Region, AnimalGroup, RangeMap, SeenAnimal (@Model)
  Data/                       AnimalDatabase (read-only SQLite), AnimalLibrary, TaxonMediaService
  Views/                      Explore, region picker, animal list/detail, range map, life list, settings (export / import)
  Resources/AnimalGuide.sqlite  Catalog generated by the data pipeline (species, regions)
  Resources/AnimalRanges.sqlite Simplified range map of every species
  Resources/AnimalNames.sqlite  Animal names in other languages (attached to the catalog)
  Resources/AnimalSounds.sqlite Lists of iNaturalist recordings (attached to the catalog)
AnimalGuideWidget/            Home screen and lock screen widget (WidgetKit extension)
AnimalGuideShare/             "Wildtome" in the share sheet: opens a photo in Identify Photo
Shared/                       Code used by the app and its extensions (widget snapshot, shared photo)
BatchClassify/                Mac tool: identifies many photos and writes the names into their metadata
DataPipeline/                 Python script that builds both SQLite files from iNaturalist data
```

Open `AnimalGuide.xcodeproj` in Xcode 27 and run the **AnimalGuide** scheme. Before running
on a device, set your development team under *Signing & Capabilities*.

## Data

The bundled catalog `AnimalGuide/Resources/AnimalGuide.sqlite` is built offline by
[`DataPipeline/build_database.py`](DataPipeline/README.md) from:

- the [iNaturalist taxonomy DwC-A](https://www.inaturalist.org/taxa/inaturalist-taxonomy.dwca.zip),
  which provides scientific names, classification and vernacular names;
- the [iNaturalist Open Range Maps](https://www.inaturalist.org/pages/range_maps) (geomodel
  GeoPackages, CC BY 4.0), which provide one range polygon per taxon;
- [Natural Earth](https://www.naturalearthdata.com) 1:10m country borders (public domain).

The pipeline adds a species to a country when its range map covers at least 2 % of the country,
at least 25,000 km² of it, or a quarter of the species' range (border spill-over is ignored), then combines countries
into subregions and continents. See [DataPipeline/README.md](DataPipeline/README.md) for
the details and tuning options. [`DataPipeline/build_traits.py`](DataPipeline/README.md#animal-characteristics-build_traitspy)
then adds the animal characteristics, after [`build_links.py`](DataPipeline/README.md#ids-in-other-databases-build_linkspy)
has linked every animal to its ids in GBIF, NCBI, ITIS, IUCN, FishBase, EOL and Avibase and to its Wikipedia
articles through Wikidata. The iNaturalist taxon id stays the app's only animal id; new sources join through
these ids. To refresh the data, rebuild the database and run
the app again.

## CI and TestFlight

- `.github/workflows/build.yml` builds for the iOS Simulator on every push to `main` and on pull requests,
  then runs the unit tests (`AnimalGuideTests`) on a simulator. It needs no secrets.
- Unit tests (Swift Testing, hosted in the app so they can open the bundled catalog) cover the animal
  finder's ranking, the list filters, life list export/import and duplicate merging, the iNaturalist and
  eBird CSV import, the merging of several selected regions, the catalog search and the photo-ID
  "clear match" rule. Run them with ⌘U in Xcode or
  `xcodebuild test -project AnimalGuide.xcodeproj -scheme AnimalGuide -destination 'platform=iOS Simulator,name=iPhone 17'`.
- `.github/workflows/testflight.yml` runs on pushes to `main` or manually (*Actions → TestFlight →
  Run workflow*). It archives the app, signs it with Xcode cloud signing via an App Store
  Connect API key, and uploads it to TestFlight. The build number is the workflow run number
  (plus `BUILD_NUMBER_OFFSET`).

Repository secrets needed for TestFlight:

| Secret | Value |
|---|---|
| `APP_STORE_CONNECT_KEY_ID` | Key ID of an App Store Connect API key with the **Admin** role, which cloud signing requires |
| `APP_STORE_CONNECT_ISSUER_ID` | Issuer ID shown above the key list |
| `APP_STORE_CONNECT_PRIVATE_KEY` | Full contents of the downloaded `AuthKey_XXXX.p8`, including the BEGIN/END lines |
| `APPLE_TEAM_ID` | 10-character Apple Developer Team ID |

The app record for `com.mowolf.AnimalGuide` must exist in App Store Connect before the
first upload.

### Widget and iCloud sync (one-time setup)

The widget and iCloud sync need capabilities that the CI's API key cannot register. Until they
are set up, TestFlight builds leave out the widget and sync (the life list then stays on the
device). In the [developer portal](https://developer.apple.com/account/resources/identifiers/list):

1. **Identifiers → App Groups → +**: `group.com.mowolf.AnimalGuide`.
2. **Identifiers → iCloud Containers → +**: `iCloud.com.mowolf.AnimalGuide`.
3. **App ID `com.mowolf.AnimalGuide`**: enable *App Groups* (assign the group), *iCloud*
   (CloudKit, assign the container) and *Push Notifications*.
4. **App IDs → +**: `com.mowolf.AnimalGuide.Widget` with *App Groups* (assign the group).
5. Run a signed debug build on an iCloud-enabled device to initialize the development schema
   from the current models. In the CloudKit Console, deploy the development schema changes
   to production before distributing a sync-enabled TestFlight build. Repeat this step after
   SwiftData schema changes, including the sighting backup identifier.
6. In GitHub, *Settings → Secrets and variables → Actions → Variables*, set
   `APP_CAPABILITIES` to `enabled` and run the TestFlight workflow. Confirm **Add entitlements
   to the archive** succeeded and **Remove the widget** was skipped.
7. On two devices signed in to the same iCloud account, install that build. Add a sighting with
   a photo and a tagged animal on one device, then verify both appear on the other. Confirm
   *Settings → Life List → iCloud Sync* reports a successful sync. Add the widget and check
   that its region and seen count update after marking another animal seen.

The archive is built unsigned, so the workflow ad-hoc signs it with the entitlement files before
exporting; otherwise the export would drop the entitlements.

### Share extension (one-time setup)

The share extension puts Wildtome in the share sheet's row of apps. TestFlight builds leave it
out until its App ID exists (the app then only offers "Open in Wildtome" further down the sheet):

1. In the [developer portal](https://developer.apple.com/account/resources/identifiers/list),
   **App IDs → +**: `com.mowolf.AnimalGuide.Share` with *App Groups*. Then open the new ID and
   assign the group `group.com.mowolf.AnimalGuide` under *App Groups → Configure*.
2. In GitHub, *Settings → Secrets and variables → Actions → Variables*, add
   `APP_SHARE_EXTENSION` with the value `enabled`, and run the TestFlight workflow.

### Sighting times

Sightings can keep the time of day (`Sighting.minuteOfDay`, synced as `CD_minuteOfDay`). iCloud's
production database refuses records with a field it doesn't know, so TestFlight builds leave times
out until the field is deployed; builds from Xcode record them:

1. Import the schema into development: `xcrun cktool import-schema --team-id A6XJ4R7PFK
   --container-id iCloud.com.mowolf.AnimalGuide --environment development --file CloudKit/schema.ckdb`.
2. In the CloudKit Console, **Deploy Schema Changes** to production.
3. Set the Actions variable `SIGHTING_TIME` to `enabled` and run the TestFlight workflow.

### Shared animal links

Animal pages share `https://mowolf.github.io/Safari-app/animal/?id=4954&name=Grey%20Heron`.
iOS opens the bundled animal record by ID. The [GitHub Pages website](web/README.md) is built from `web/`, with a custom-scheme
button to open the app from Safari and an App Store or TestFlight link once configured.

Before enabling `APP_LINKS=enabled` in this repository's Actions variables, enable
**Associated Domains** for `com.mowolf.AnimalGuide` in the Apple Developer portal and verify
that `https://mowolf.github.io/.well-known/apple-app-site-association` serves the matching Apple
association file (see [web/README.md](web/README.md)); until then, links open the web page and
its button opens the app. Then install a newly
signed build and tap a shared link from Messages or Notes. This flag is independent of
`APP_CAPABILITIES`.

## To do

- [ ] **Put Wildtome in the share sheet's row of apps** (see [Share extension](#share-extension-one-time-setup)):
  - [ ] Register the App ID `com.mowolf.AnimalGuide.Share` with **App Groups** in the Apple Developer portal.
  - [ ] Open the new ID, **App Groups → Configure**, and assign `group.com.mowolf.AnimalGuide`.
  - [ ] Last, set the Actions variable `APP_SHARE_EXTENSION=enabled` and run the TestFlight workflow. Then share
        a photo from Photos to Wildtome and check that it opens in Identify Photo.
- [ ] **Turn on sighting times** (see [Sighting times](#sighting-times)): deploy the iCloud schema, then set the
      Actions variable `SIGHTING_TIME=enabled` and run the TestFlight workflow. Times aren't recorded until then.
- [ ] **Review the profile page on the phone:**
  - [ ] The photo at the top sits right under the status bar, and your photos can be swiped.
  - [ ] The small map shows all your sightings at first; the corner button opens it full screen.
  - [ ] The German texts are funny enough and read well.
- [ ] **Open shared links directly in the app** (today they open the web page, whose button opens the app):
  - [ ] Create a public `mowolf/mowolf.github.io` repository with GitHub Pages enabled, and add
        `.nojekyll` and `.well-known/apple-app-site-association` (copied from the deployed
        [association file](https://mowolf.github.io/Safari-app/.well-known/apple-app-site-association)).
  - [ ] Enable **Associated Domains** for `com.mowolf.AnimalGuide` in the Apple Developer portal.
  - [ ] Set the Actions variable `APP_LINKS=enabled`, run the TestFlight workflow, and tap a shared
        link in Messages or Notes to check it.
- [ ] **Show an install button on shared link pages:** set the Actions variable `INSTALL_URL` to the
      App Store or public TestFlight link, then run **Deploy Wildtome website**.

## Future ideas

- **GBIF as a second source.** iNaturalist only has range maps for taxa with enough
  observations; species without one are included once they have at least 3 verifiable
  iNaturalist observations in a country. [GBIF](https://www.gbif.org) aggregates museum
  collections, surveys, eBird and iNaturalist, and could add species that are rarely
  photographed. Its open occurrence API lists the animal species recorded per country with
  record counts (`/v1/occurrence/search?country=KE&kingdom_key=1&facet=speciesKey`), with
  no API key. Work needed: match GBIF backbone names to iNaturalist taxa, and filter out old
  or doubtful records (e.g. by year and basis of record) so extinct or vagrant populations
  aren't listed.

## Data licences

Every data source, its licence and what has to change before the app earns money (for
example through in-app purchases) is listed in [`DATA_LICENSES.md`](DATA_LICENSES.md).
