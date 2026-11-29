# Regenerates AnimalGuide/Localizable.xcstrings (German UI strings, plurals and
# Natural Earth region names): python3 Tools/make_xcstrings.py AnimalGuide/Localizable.xcstrings
import json, sys
de = {
 "Selected": "Ausgewählt", "Choose Regions": "Regionen wählen", "Remove %@": "%@ entfernen",
 "About": "Info", "All": "Alle", "All Animals": "Alle Tiere",
 "All %lld species": "Alle %lld Arten", "All of %@": "Ganz %@", "All seen": "Alle gesehen",
 "Amphibians": "Amphibien", "Animal Groups": "Tiergruppen", "Animal Guide": "Animal Guide",
 "Animal Not Found": "Tier nicht gefunden",
 "Animal names and taxonomy come from the iNaturalist taxonomy export. Which animals live in a region is derived from the iNaturalist Open Range Maps (CC BY 4.0), intersected with Natural Earth country borders. Small spill-overs of a range across a border are ignored. Range maps are model estimates, so lists may include vagrants or miss rare species. Photos are loaded from iNaturalist and belong to their credited authors.":
   "Tiernamen und Taxonomie stammen aus dem Taxonomie-Export von iNaturalist. Welche Tiere in einer Region leben, wird aus den iNaturalist Open Range Maps (CC BY 4.0) und den Ländergrenzen von Natural Earth abgeleitet. Kleine Überlappungen eines Verbreitungsgebiets über eine Grenze werden ignoriert. Verbreitungskarten sind Modellschätzungen, daher können Listen Irrgäste enthalten oder seltene Arten fehlen. Fotos werden von iNaturalist geladen und gehören den genannten Urhebern.",
 "AnimalGuide.sqlite is not part of the app bundle. Run DataPipeline/build_database.py to create it.":
   "AnimalGuide.sqlite ist nicht in der App enthalten. Erstelle die Datei mit DataPipeline/build_database.py.",
 "Animals": "Tiere", "Arachnids": "Spinnentiere", "Birds": "Vögel", "Built": "Erstellt", "Catalog": "Katalog",
 "Change Region": "Region wechseln", "Choose Region": "Region wählen",
 "Choose a country or region to see the animals that live there.": "Wähle ein Land oder eine Region, um die dort lebenden Tiere zu sehen.",
 "Classes": "Klassen", "Close": "Schließen", "Common Name": "Name", "Continents": "Kontinente",
 "Could Not Load Animals": "Tiere konnten nicht geladen werden", "Country or region": "Land oder Region",
 "Data Sources": "Datenquellen", "Done": "Fertig", "Endemic": "Endemisch", "Endemic to %@": "Endemisch in %@",
 "Explore": "Entdecken", "Families": "Familien", "Filter": "Filter", "Fish": "Fische", "Groups": "Gruppen",
 "Hide Seen Animals": "Gesehene Tiere ausblenden", "Insects": "Insekten", "Life List": "Meine Liste",
 "Loading animals…": "Tiere werden geladen …", "Mammals": "Säugetiere", "Mark Seen": "Als gesehen markieren",
 "Mark animals as seen in Explore and they will appear on your lifetime list.": "Markiere Tiere unter „Entdecken“ als gesehen, dann erscheinen sie in deiner Liste.",
 "Mark as Seen": "Als gesehen markieren", "Molluscs": "Weichtiere", "Most Observed": "Am häufigsten beobachtet",
 "Name": "Name", "Natural Earth country borders": "Ländergrenzen von Natural Earth", "No Animals": "Keine Tiere",
 "No Endemic Animals": "Keine endemischen Tiere", "No animals live only here": "Keine Tiere leben nur hier",
 "No animals match the current filters.": "Keine Tiere entsprechen den aktuellen Filtern.",
 "None of these animals live only in %@.": "Keines dieser Tiere lebt nur in %@.",
 "Nothing Seen Yet": "Noch nichts gesehen", "Only With Common Names": "Nur mit Trivialnamen",
 "Only animals endemic to %@": "Nur in %@ endemische Tiere", "Open in iNaturalist": "In iNaturalist öffnen",
 "Orders": "Ordnungen", "Other Animals": "Andere Tiere", "Popular Safari Destinations": "Beliebte Safari-Ziele",
 "Range Map": "Verbreitungskarte", "Range map version": "Version der Verbreitungskarten", "Range": "Verbreitung",
 "Read more on Wikipedia": "Mehr auf Wikipedia", "Recently Added": "Zuletzt hinzugefügt", "Regions": "Regionen",
 "Remove": "Entfernen", "Reptiles": "Reptilien", "Scientific Name": "Wissenschaftlicher Name",
 "Search %@": "%@ durchsuchen", "Search all animals in %@": "Alle Tiere in %@ durchsuchen",
 "Search your life list": "Deine Liste durchsuchen", "Seen": "Gesehen",
 "Show All Animals": "Alle Tiere zeigen", "Show All": "Alle zeigen", "Show range map": "Verbreitungskarte zeigen",
 "Sort By": "Sortieren nach", "Sort": "Sortieren", "Taxonomy": "Taxonomie",
 "This animal is no longer in the catalog.": "Dieses Tier ist nicht mehr im Katalog.",
 "Unclassified": "Nicht zugeordnet", "Unmark Seen": "Nicht gesehen",
 "View on iNaturalist": "Auf iNaturalist ansehen",
 "Where %@ is expected to occur, from the iNaturalist Open Range Map.": "Wo %@ laut der iNaturalist Open Range Map vorkommt.",
 "Where are you exploring?": "Wo bist du unterwegs?", "iNaturalist Open Range Maps": "iNaturalist Open Range Maps",
 "iNaturalist Taxonomy": "iNaturalist-Taxonomie", "of %lld %@": "von %lld %@", "seen here": "hier gesehen",
 "seen": "gesehen", "since %@": "seit %@", "animal seen": "Tier gesehen", "animals seen": "Tiere gesehen",
 "Phylum": "Stamm", "Class": "Klasse", "Order": "Ordnung", "Family": "Familie", "Genus": "Gattung", "Rank": "Rang",
 "Date": "Datum", "Location": "Ort", "Country": "Land", "None": "Keine Angabe",
 "Place, e.g. Masai Mara": "Ort, z. B. Masai Mara", "Delete Sighting": "Sichtung löschen",
 "New Sighting": "Neue Sichtung", "Edit Sighting": "Sichtung bearbeiten", "Save": "Sichern", "Edit": "Bearbeiten",
 "Where It Lives": "Verbreitungsgebiet", "All Countries": "Alle Länder", "Unknown location": "Unbekannter Ort",
 "No date": "Kein Datum", "Remove from your life list?": "Aus deiner Liste entfernen?",
 "Its recorded sightings will be deleted too.": "Die erfassten Sichtungen werden ebenfalls gelöscht.",
 "Add Date & Location": "Datum & Ort hinzufügen", "Add Another Sighting": "Weitere Sichtung hinzufügen",
 "Settings": "Einstellungen", "Cancel": "Abbrechen", "Sightings": "Sichtungen", "Version": "Version", "OK": "OK",
 "Export Life List": "Liste exportieren", "Import Life List": "Liste importieren",
 "Exports every animal on your life list with its sightings as a JSON file. Importing adds the animals and sightings from such a file; nothing on your list is removed or overwritten.":
   "Exportiert alle Tiere deiner Liste mit ihren Sichtungen als JSON-Datei. Beim Import werden die Tiere und Sichtungen aus so einer Datei hinzugefügt; nichts auf deiner Liste wird entfernt oder überschrieben.",
 "Export Failed": "Export fehlgeschlagen", "Import Failed": "Import fehlgeschlagen",
 "Life List Imported": "Liste importiert",
 "New animals: %lld\nNew sightings: %lld": "Neue Tiere: %1$lld\nNeue Sichtungen: %2$lld",
 "This file is not an Animal Guide life list.": "Diese Datei ist keine Liste aus Animal Guide.",
 "This life list was exported by a newer version of Animal Guide.": "Diese Liste wurde mit einer neueren Version von Animal Guide exportiert.",
 "Location access is turned off. Allow it for Animal Guide in Settings.": "Der Standortzugriff ist ausgeschaltet. Erlaube ihn für Animal Guide in den Einstellungen.",
 "Could not determine your location.": "Dein Standort konnte nicht ermittelt werden.",
 "Use Current Location": "Aktuellen Standort verwenden", "Locating…": "Standort wird ermittelt …",
 "Choose on Map": "Auf Karte wählen", "Use This Location": "Diesen Ort verwenden", "Remove Pin": "Markierung entfernen",
 "Coordinates": "Koordinaten", "Map": "Karte", "Satellite": "Satellit", "GPS position": "GPS-Position",
 "Only Animals Living Here": "Nur Tiere, die hier leben", "Remove Location Filter": "Ortsfilter entfernen",
 "Finding animals…": "Tiere werden gesucht …", "No animals here": "Hier leben keine Tiere",
 "Use your location or pick a spot on the map": "Nutze deinen Standort oder wähle einen Punkt auf der Karte",
 "Only animals living near %@": "Nur Tiere, die bei %@ leben", "No Animals Here": "Keine Tiere hier",
 "None of these animals live at this place.": "Keines dieser Tiere lebt an diesem Ort.",
 "Photos": "Fotos", "Saved Photos": "Gespeicherte Fotos", "Delete Saved Photos": "Gespeicherte Fotos löschen",
 "Photos and descriptions are saved on this device once they have loaded, so they show again without a connection.":
   "Fotos und Beschreibungen werden nach dem ersten Laden auf diesem Gerät gespeichert, damit sie auch ohne Verbindung angezeigt werden.",
 # Natural Earth subregions and continents
 "Africa": "Afrika", "Asia": "Asien", "Europe": "Europa", "North America": "Nordamerika",
 "South America": "Südamerika", "Oceania": "Ozeanien", "Antarctica": "Antarktis",
 "Seven seas (open ocean)": "Sieben Meere (offener Ozean)", "Eastern Africa": "Ostafrika",
 "Middle Africa": "Zentralafrika", "Northern Africa": "Nordafrika", "Southern Africa": "Südliches Afrika",
 "Western Africa": "Westafrika", "Caribbean": "Karibik", "Central America": "Mittelamerika",
 "Northern America": "Nördliches Amerika", "Central Asia": "Zentralasien", "Eastern Asia": "Ostasien",
 "South-Eastern Asia": "Südostasien", "Southern Asia": "Südasien", "Western Asia": "Westasien",
 "Eastern Europe": "Osteuropa", "Northern Europe": "Nordeuropa", "Southern Europe": "Südeuropa",
 "Western Europe": "Westeuropa", "Australia and New Zealand": "Australien und Neuseeland",
 "Melanesia": "Melanesien", "Micronesia": "Mikronesien", "Polynesia": "Polynesien",
}
# key: (en one, en other, de one, de other)
plurals = {
 "%lld species": ("%lld species", "%lld species", "%lld Art", "%lld Arten"),
 "%lld animals": ("%lld animal", "%lld animals", "%lld Tier", "%lld Tiere"),
 "%lld countries": ("%lld country", "%lld countries", "%lld Land", "%lld Länder"),
 "Found in %lld countries": ("Found in %lld country", "Found in %lld countries", "In %lld Land", "In %lld Ländern"),
 "%lld animals live nowhere else": ("%lld animal lives nowhere else", "%lld animals live nowhere else",
                                    "%lld Tier lebt nur hier", "%lld Tiere leben nur hier"),
 "%lld sightings": ("%lld sighting", "%lld sightings", "%lld Sichtung", "%lld Sichtungen"),
 "%lld animals live here": ("%lld animal lives here", "%lld animals live here", "%lld Tier lebt hier", "%lld Tiere leben hier"),
 "%lld seen": ("%lld seen", "%lld seen", "%lld gesehen", "%lld gesehen"),
 "Showing %lld of %lld matches. Refine your search to see more.": None,
}
def unit(v): return {"stringUnit": {"state": "translated", "value": v}}
strings = {k: {"localizations": {"de": unit(v)}} for k, v in de.items()}
manual = {"Africa","Asia","Europe","North America","South America","Oceania","Antarctica","Seven seas (open ocean)",
          "Eastern Africa","Middle Africa","Northern Africa","Southern Africa","Western Africa","Caribbean",
          "Central America","Northern America","Central Asia","Eastern Asia","South-Eastern Asia","Southern Asia",
          "Western Asia","Eastern Europe","Northern Europe","Southern Europe","Western Europe",
          "Australia and New Zealand","Melanesia","Micronesia","Polynesia"}
for k in manual:
    strings[k]["extractionState"] = "manual"
for k, forms in plurals.items():
    if forms is None:
        strings[k] = {"localizations": {"de": unit("%1$lld von %2$lld Treffern. Verfeinere die Suche, um mehr zu sehen.")}}
        continue
    en1, en2, de1, de2 = forms
    strings[k] = {"localizations": {
        "en": {"variations": {"plural": {"one": unit(en1), "other": unit(en2)}}},
        "de": {"variations": {"plural": {"one": unit(de1), "other": unit(de2)}}},
    }}
json.dump({"sourceLanguage": "en", "strings": dict(sorted(strings.items())), "version": "1.0"},
          open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print(len(strings), "strings")
