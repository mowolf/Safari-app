# TODO

Ideas and open points to review later. Done so far: photo app icons with a picker,
home screen widget, iCloud sync, offline download, introduction, tags and wishlist,
sighting notes and photos.

## Feature ideas

- **Trip mode.** Group sightings into trips (e.g. "Kenya 2026") with dates, a map of the
  trip's sightings and a trip summary (new animals, totals per group).
- **Share card.** Render an animal (photo, name, date and place seen) or the life list total
  as an image for sharing on social media.
- **Photo identification.** Pick a photo from the camera roll and suggest animals, combined
  with the existing finder (region, size, colours). Could use the photo's GPS and date to
  fill in the sighting location.
- **Sightings map.** All sightings with a GPS position on one map, filterable by group or trip.
- **Checklists and badges.** Lists such as the Big Five, the "Ugly Five" or the endemic birds
  of a country, with progress and a badge when complete.

- **Camera in the sighting editor.** Photos come from the photo library; a "Take Photo"
  button (needs a camera usage description) would save a step in the field.
- **Photos in the export.** The JSON export leaves out sighting photos; a zip with the images
  would make it a complete backup.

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
