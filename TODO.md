# TODO

Ideas and open points to review later. Done so far: photo app icons with a picker,
home screen widget, iCloud sync, offline download, introduction, tags and wishlist,
sighting notes and photos.

## Feature ideas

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
- **Photo identification.** Pick a photo from the camera roll and suggest animals, combined
  with the existing finder (region, size, colours). Could use the photo's GPS and date to
  fill in the sighting location.
- **Sightings map.** All sightings with a GPS position on one map, filterable by group or trip.
- **Checklists and badges.** Lists such as the Big Five, the "Ugly Five" or the endemic birds
  of a country, with progress and a badge when complete.


## Before App Store submission

- **Set up the widget and iCloud capabilities** in the developer portal and set the GitHub
  variable `APP_CAPABILITIES` = `enabled` (steps in README → CI and TestFlight). Until then
  TestFlight builds have no widget and no sync.

- **Privacy policy URL** for App Store Connect (required even though no data is collected;
  "Data Not Collected" is the honest privacy label).
- **CloudKit schema in production.** TestFlight and App Store builds use the production
  CloudKit environment, which only accepts record types that were deployed there. Run a debug
  build once from Xcode on a device signed in to iCloud (creates the schema in development),
  then deploy it in the CloudKit Console (iCloud.com.mowolf.AnimalGuide → Deploy Schema Changes).
  Do this again after model changes (tags and sighting photos added new record types).
- **Screenshots** for iPhone and iPad (13"), including the widget and the icon picker. In App Store
  Connect, keep *Make this app available on Mac* (Apple silicon) enabled under Pricing and Availability.
- **Photo licences.** Animal photos are loaded from iNaturalist with the photographer's licence;
  some are CC BY-NC. Keep the app free (or switch to commercially licensed photos) and credit
  iNaturalist in the App Store description. The credit on the animal page is cut to one line.
- **Accessibility pass** with large text and VoiceOver, especially the animal finder tiles.

## Code

- **Review notes (Dec 2026), not fixed yet.**
  - Tag lists: rows have no seen circle or swipe-to-mark-seen (memberships store names, not
    catalog animals; cards load the animal on demand and could be reused), and the filter
    sheet offers no animal characteristics, unlike the life list and Explore.
  - Explore's search results ignore *Hide Seen* and *Only With Common Names*, which the
    species lists and finder results apply.
  - The finder counts a biome from 5 % of the range (`AnimalFinder.biomeShare`), the list
    filters from 10 % (`Landscape.biomeShare`), so "Forest" can match different animals.
  - Seen button differs: on cards a tap on a seen animal offers a sighting, in rows it
    unmarks the animal.
  - `TaxonPhoto.largeURL` and `TaxonMedia.largePhotoURL` duplicate the same URL rewrite.

- **Native Mac app.** The Mac currently runs the iPad app. A Mac Catalyst build would get a real Mac
  window, menus and alternate icons, but needs its own archive and upload in the TestFlight workflow.

- **Tests.** Unit tests for the animal finder's ranking, life list import/export and
  duplicate merging, and the merging of several selected regions.
- **App size.** The two bundled databases add about 136 MB. Over 200 MB the App Store asks
  before downloading on mobile data; consider on-demand resources or trimming invertebrates.
- **Widget deep links.** Tapping the widget opens the app; it could open the life list or the
  tapped animal instead.
- **Offline download in the background.** It currently needs the app open (screen stays on).
  A background `URLSession` could keep downloading photos when the app is closed.
