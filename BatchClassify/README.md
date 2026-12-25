# Batch Classify (Mac)

A Mac-only tool that identifies the animals or plants in many photos at once and writes the
species into each photo's metadata as *Common name (Latin name)*, e.g. *Lion (Panthera leo)*.

It uses the same identification as the app's *Identify Photo*: BioCLIP 2 on the device, weighted by
where and when the photo was taken (range maps, bundled local counts and, online, nearby
iNaturalist observations). The code and data are shared with the app (`AnimalGuide/Data`,
`AnimalGuide/Models`, `AnimalGuide/Resources`, `MLModels`). The tool has its own project here, so
the app's project stays iOS-only.

## Use

Open `BatchClassify/BatchClassify.xcodeproj` and run the *BatchClassify* scheme (My Mac).
Then drop photos or folders into the window, or use *Add Photos…* (⌘O). From the
command line: `open -a "Batch Classify" --args --add ~/Pictures/Safari`.

- **Look for:** animals, plants & fungi, or both. With *Skip photos without animals or plants*
  on, Apple's Vision framework checks each photo first (the same labels as the app's photo
  picker filter, `NaturePhotoContents`), and only the matching catalogs are searched.
- **Date and GPS** come from the EXIF data, or from an XMP sidecar next to a raw file (one
  written by Lightroom or a geotagger). Photos without them are identified from the picture alone.
- **Write sure matches:** a name is written when the best suggestion reaches the probability
  (80 % by default) and BioCLIP calls it a clear match. The other photos wait under *Review*.
- **Review every photo:** nothing is written until you look. Review shows one photo at a time
  with its five best suggestions: → or Return accepts, ← skips, 1–5 picks another suggestion.
- **Metadata:** title, description and (optionally) keywords, with names in any language
  the catalog has. Text a photo already has is added to, replaced or kept. A name that is
  already there isn't added again.

## Where it writes

- **JPEG, TIFF, PNG:** embedded XMP (`dc:title`, `dc:description`, `dc:subject`). ImageIO
  copies the image data unchanged, and also updates the IPTC title and caption when the file
  already has an IPTC block.
- **Raw files (NEF, CR3, ARW, DNG …), HEIC and others:** an XMP sidecar named like the photo
  (`DSC_0001.NEF` → `DSC_0001.xmp`), as Lightroom, Capture One and Photo Mechanic read it.
  An existing sidecar is updated, and everything else in it (develop settings, ratings,
  GPS) stays.

## Notes

- The app sandbox is off: sidecars next to the photos couldn't be written otherwise.
- The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from
  `project.yml`. After changing it, run `cd BatchClassify && xcodegen`. CI compiles the
  tool on every push (`.github/workflows/build.yml`).
- Shared files that need iOS-only parts of the app get small stand-ins in `Sources/Catalog.swift`
  (`AnimalLibrary`, `GeoPoint`, `LocationLookup` and a few names).
- English only for now. The app's German strings come from `Tools/make_xcstrings.py`; the tool
  doesn't use them yet.
