# Regenerates AnimalGuide/Localizable.xcstrings (German UI strings, plurals and
# Natural Earth region names) and the widget's catalog:
#   python3 Tools/make_xcstrings.py AnimalGuide/Localizable.xcstrings AnimalGuideWidget/Localizable.xcstrings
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
 "Best Match": "Beste Übereinstimmung", "Tag": "Tag", "Where": "Wo", "Show": "Anzeigen", "Filters": "Filter", "Anywhere": "Überall",
 "Remove filter %@": "Filter %@ entfernen",
 "Show as Cards": "Als Karten zeigen", "Show as List": "Als Liste zeigen",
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
 "Your life list syncs through iCloud to your other devices. Exports every animal on your life list with its sightings, notes and tags as a JSON file (without photos). Importing adds the animals, sightings and tags from such a file; nothing on your list is removed or overwritten.":
   "Deine Liste wird über iCloud mit deinen anderen Geräten abgeglichen. Exportiert alle Tiere deiner Liste mit ihren Sichtungen, Notizen und Tags als JSON-Datei (ohne Fotos). Beim Import werden die Tiere, Sichtungen und Tags aus so einer Datei hinzugefügt; nichts auf deiner Liste wird entfernt oder überschrieben.",
 "Export Failed": "Export fehlgeschlagen", "Import Failed": "Import fehlgeschlagen",
 "Life List Imported": "Liste importiert",
 "New animals: %lld\nNew sightings: %lld\nNew tagged animals: %lld": "Neue Tiere: %1$lld\nNeue Sichtungen: %2$lld\nNeu getaggte Tiere: %3$lld",
 "This file is not an Animal Guide life list.": "Diese Datei ist keine Liste aus Animal Guide.",
 "This life list was exported by a newer version of Animal Guide.": "Diese Liste wurde mit einer neueren Version von Animal Guide exportiert.",
 "Location access is turned off. Allow it for Animal Guide in Settings.": "Der Standortzugriff ist ausgeschaltet. Erlaube ihn für Animal Guide in den Einstellungen.",
 "Could not determine your location.": "Dein Standort konnte nicht ermittelt werden.",
 "Use Current Location": "Aktuellen Standort verwenden", "Locating…": "Standort wird ermittelt …",
 "Choose on Map": "Auf Karte wählen", "Use This Location": "Diesen Ort verwenden", "Remove Pin": "Markierung entfernen",
 "Coordinates": "Koordinaten", "Map": "Karte", "Satellite": "Satellit", "GPS position": "GPS-Position",
 "Only Animals Living Here": "Nur Tiere, die hier leben", "Remove Location Filter": "Ortsfilter entfernen",
 "Finding animals…": "Tiere werden gesucht …",
 "Only animals living near %@": "Nur Tiere, die bei %@ leben", "No Animals Here": "Keine Tiere hier",
 "None of these animals live at this place.": "Keines dieser Tiere lebt an diesem Ort.",
 "Photos": "Fotos", "Saved Photos": "Gespeicherte Fotos", "Delete Saved Photos": "Gespeicherte Fotos löschen",
 # Animal characteristics and the animal finder
 "Length": "Länge", "Head and body": "Kopf-Rumpf", "Snout to vent": "Schnauze bis Kloake",
 "Length without tail fin": "Länge ohne Schwanzflosse", "Length to tail fork": "Länge bis zur Schwanzgabel",
 "Tiny": "Winzig", "Small": "Klein", "Medium": "Mittel", "Large": "Groß", "Very Large": "Sehr groß",
 "Sparrow or smaller": "Spatz oder kleiner", "Thrush to starling": "Drossel bis Star",
 "Pigeon to crow": "Taube bis Krähe", "Duck to eagle": "Ente bis Adler", "Goose or bigger": "Gans oder größer",
 "Mouse-sized": "Mausgroß", "Rat to cat": "Ratte bis Katze", "Fox to dog": "Fuchs bis Hund",
 "Antelope to lion": "Antilope bis Löwe", "Buffalo or bigger": "Büffel oder größer",
 "Males are larger": "Männchen sind größer", "Females are larger": "Weibchen sind größer",
 "Both sexes are about the same size": "Beide Geschlechter sind etwa gleich groß",
 "Males and females look different": "Männchen und Weibchen sehen verschieden aus",
 "Males and females look alike": "Männchen und Weibchen sehen gleich aus",
 "Black": "Schwarz", "White": "Weiß", "Grey": "Grau", "Brown": "Braun", "Orange": "Orange", "Red": "Rot",
 "Yellow": "Gelb", "Green": "Grün", "Blue": "Blau", "Purple": "Lila", "Pink": "Rosa",
 "Spots": "Flecken", "Stripes": "Streifen", "Bands or Bars": "Bänder oder Binden", "Mottled": "Gesprenkelt",
 "Shiny or Metallic": "Glänzend oder metallisch",
 "Forest": "Wald", "Woodland": "Lichter Wald", "Shrubland": "Buschland", "Grassland": "Grasland",
 "Desert": "Wüste", "Rocky areas": "Felsen", "Wetlands": "Feuchtgebiete", "Rivers and lakes": "Flüsse und Seen",
 "Coasts": "Küsten", "Open sea": "Offenes Meer", "Reefs": "Riffe", "Towns and farmland": "Siedlungen und Ackerland",
 "Tropical rainforest": "Tropischer Regenwald", "Tropical dry forest": "Tropischer Trockenwald",
 "Temperate forest": "Laub- und Mischwald", "Conifer forest": "Nadelwald", "Taiga": "Taiga",
 "Savanna": "Savanne", "Steppe and prairie": "Steppe und Prärie", "Flooded grassland": "Überschwemmungsgrasland",
 "Mountain grassland": "Gebirgsgrasland", "Tundra": "Tundra", "Mediterranean scrub": "Mediterranes Buschland",
 "Desert and dry scrub": "Wüste und Trockenbusch", "Mangroves": "Mangroven", "Rock and ice": "Fels und Eis",
 "Sea": "Meer",
 "On the ground": "Am Boden", "In trees and bushes": "In Bäumen und Büschen", "In or on water": "Im oder auf dem Wasser",
 "In the air": "In der Luft", "Underground": "Unter der Erde",
 "By day": "Tagsüber", "At dawn and dusk": "In der Dämmerung", "At night": "Nachts",
 "Insects and other invertebrates": "Insekten und andere Wirbellose",
 "Mice, birds and other vertebrates": "Mäuse, Vögel und andere Wirbeltiere", "Carrion": "Aas", "Fruit": "Früchte",
 "Seeds": "Samen", "Nectar": "Nektar", "Leaves, grass and other plants": "Blätter, Gras und andere Pflanzen",
 "Plankton": "Plankton", "A bit of everything": "Allesfresser",
 "Stays all year": "Bleibt das ganze Jahr", "Some populations migrate": "Teilzieher", "Migratory": "Zugvogel",
 "Savanna and grassland": "Savanne und Grasland", "Rivers, lakes and wetlands": "Flüsse, Seen und Feuchtgebiete",
 "Coast and sea": "Küste und Meer", "Mountains and rocks": "Berge und Felsen", "Tundra and ice": "Tundra und Eis",
 "Sea and reefs": "Meer und Riffe", "Coasts and mangroves": "Küsten und Mangroven",
 "Any Habitat": "Alle Lebensräume", "Habitat: %@": "Lebensraum: %@", "Show All Habitats": "Alle Lebensräume zeigen",
 "No Animals in This Habitat": "Keine Tiere in diesem Lebensraum",
 "None of these animals are known to live in this habitat.": "Von keinem dieser Tiere ist bekannt, dass es in diesem Lebensraum lebt.",
 "Choose what you remember about the animal. Animals that live in %@ are ranked by how well they match; you can skip anything you're unsure about.":
   "Wähle, woran du dich bei dem Tier erinnerst. Die Tiere, die in %@ leben, werden danach sortiert, wie gut sie passen; was du nicht sicher weißt, kannst du auslassen.",
 "Animal Group": "Tiergruppe", "Size": "Größe",
 "Sizes are relative to the animal group: a large bird is duck-sized, a large insect is a big beetle.":
   "Größen beziehen sich auf die Tiergruppe: Ein großer Vogel ist so groß wie eine Ente, ein großes Insekt wie ein großer Käfer.",
 "Colours": "Farben", "Pattern": "Muster", "Landscape": "Landschaft", "Where Was It?": "Wo war es?",
 "Time of Day": "Tageszeit", "Identify an Animal": "Tier bestimmen", "Identify": "Bestimmen", "Reset": "Zurücksetzen",
 "Best Matches": "Beste Treffer", "Possible Matches": "Mögliche Treffer",
 "Showing %lld of %lld animals. Choose more features to narrow the list.":
   "%1$lld von %2$lld Tieren. Wähle weitere Merkmale, um die Liste einzugrenzen.",
 "No Matching Animals": "Keine passenden Tiere",
 "Try fewer features or a neighbouring size.": "Versuche es mit weniger Merkmalen oder einer benachbarten Größe.",
 "What did you see? Size, colour, place …": "Was hast du gesehen? Größe, Farbe, Ort …",
 "Opens your life list": "Öffnet deine Liste", "Any Size": "Beliebige Größe", "Move the slider to choose a size.": "Schieb den Regler, um eine Größe zu wählen.",
 "Characteristics": "Merkmale", "Males and Females": "Männchen und Weibchen", "Habitat": "Lebensraum",
 "Lives": "Lebt", "Active": "Aktiv", "Eats": "Nahrung", "Migration": "Zugverhalten",
 "Biomes in Its Range": "Biome im Verbreitungsgebiet", "Wingspan %@": "Spannweite %@", "Weight %@": "Gewicht %@",
 "Sources: %@.": "Quellen: %@.",
 "Colours, patterns and some sizes are read from the Wikipedia description and can be incomplete.":
   "Farben, Muster und manche Größen stammen aus der Wikipedia-Beschreibung und können unvollständig sein.",
 "Animal Characteristics": "Tiermerkmale", "AVONET (birds)": "AVONET (Vögel)",
 "EltonTraits (birds and mammals)": "EltonTraits (Vögel und Säugetiere)", "PanTHERIA (mammals)": "PanTHERIA (Säugetiere)",
 "Amniote Life History Database": "Amniote Life History Database", "AmphiBIO (amphibians)": "AmphiBIO (Amphibien)",
 "FishBase (fish)": "FishBase (Fische)", "Plumage colouration, Dale et al. 2015": "Gefiederfärbung, Dale et al. 2015",
 "RESOLVE Ecoregions 2017": "RESOLVE Ecoregions 2017", "Wikipedia": "Wikipedia",
 "Size, sex differences, habitat, activity, diet, lifespan, young and social life come from these open trait datasets, matched by scientific name or, through Wikidata, by the species' ids in other databases. Biomes are measured by laying each range map over the RESOLVE Ecoregions 2017 map (CC BY 4.0). Colours and patterns are read from English Wikipedia descriptions. Values are typical for the species and can be missing, especially for insects and other invertebrates. Full articles are loaded from Wikipedia (CC BY-SA 4.0) in your language when available and saved for offline use.":
   "Größe, Geschlechtsunterschiede, Lebensraum, Aktivität, Nahrung, Lebensdauer, Nachwuchs und Sozialleben stammen aus diesen offenen Merkmalsdatensätzen, zugeordnet über den wissenschaftlichen Namen oder, über Wikidata, über die Kennungen der Art in anderen Datenbanken. Die Biome werden ermittelt, indem jede Verbreitungskarte über die Karte RESOLVE Ecoregions 2017 (CC BY 4.0) gelegt wird. Farben und Muster stammen aus den Beschreibungen der englischen Wikipedia. Die Werte sind typisch für die Art und können fehlen, besonders bei Insekten und anderen Wirbellosen. Vollständige Artikel werden von Wikipedia (CC BY-SA 4.0) in deiner Sprache geladen, wenn vorhanden, und für die Offline-Nutzung gespeichert.",
 "Meiri 2018, lizard life history": "Meiri 2018, Lebensdaten von Echsen",
 "IUCN Red List (via Wikidata)": "Rote Liste der IUCN (über Wikidata)",
 # Life history and Red List
 "Lays eggs": "Legt Eier", "Gives birth to live young": "Bringt lebende Junge zur Welt",
 "Eggs hatch into larvae or tadpoles": "Aus den Eiern schlüpfen Larven oder Kaulquappen",
 "Venomous": "Giftig", "Can bite or injure": "Kann beißen oder verletzen", "Poisonous to eat": "Giftig beim Verzehr",
 "Least Concern": "Nicht gefährdet", "Near Threatened": "Potenziell gefährdet", "Vulnerable": "Gefährdet",
 "Endangered": "Stark gefährdet", "Critically Endangered": "Vom Aussterben bedroht",
 "Extinct in the Wild": "In der Natur ausgestorben", "Extinct": "Ausgestorben", "Data Deficient": "Ungenügende Datenlage",
 "IUCN Red List": "Rote Liste der IUCN", "Caution": "Vorsicht", "Depth": "Tiefe", "Social Life": "Sozialleben",
 "Home Range": "Streifgebiet", "About %@": "Etwa %@", "Young": "Junge", "Offspring": "Nachwuchs", "Eggs": "Eier",
 "Pregnancy": "Tragzeit", "Incubation": "Brutdauer", "Sexual Maturity": "Geschlechtsreife", "Lifespan": "Lebensdauer",
 "Up to %@": "Bis zu %@", "Mostly alone": "Meist allein", "Groups of about %@": "Gruppen von etwa %@ Tieren",
 "About %@ per litter": "Etwa %@ pro Wurf", "About %@ per clutch": "Etwa %@ pro Gelege",
 "About %@ per litter or clutch": "Etwa %@ pro Wurf oder Gelege", "Every %@": "Alle %@",
 "Once a year": "Einmal im Jahr", "%@ times a year": "%@-mal im Jahr",
 "Dense vegetation": "Dichte Vegetation", "Semi-open country": "Halboffenes Gelände", "Open country": "Offenes Gelände",
 "Elevation": "Höhenlage", "Winter": "Winter", "Hibernates or goes into torpor": "Hält Winterschlaf oder fällt in Starre",
 "Weaning": "Entwöhnung",
 "COMBINE (mammals)": "COMBINE (Säugetiere)", "AnAge (lifespans)": "AnAge (Lebensdauer)",
 # Wikipedia article
 "Read Full Article": "Ganzen Artikel lesen",
 "Opens the Wikipedia article, also available offline": "Öffnet den Wikipedia-Artikel, auch offline verfügbar",
 "Opens the English Wikipedia article, also available offline": "Öffnet den englischen Wikipedia-Artikel, auch offline verfügbar",
 "This article is not available in your language.": "Diesen Artikel gibt es nicht in deiner Sprache.",
 "Contents": "Inhalt", "Open on Wikipedia": "Auf Wikipedia öffnen",
 "Text from Wikipedia, available under the Creative Commons Attribution-ShareAlike licence (CC BY-SA 4.0). Images, references and tables are left out.":
   "Text aus Wikipedia, verfügbar unter der Lizenz Creative Commons Namensnennung – Weitergabe unter gleichen Bedingungen (CC BY-SA 4.0). Bilder, Einzelnachweise und Tabellen sind weggelassen.",
 "Sighting Location": "Ort der Sichtung", "Current Location": "Aktueller Standort",
 "Only animals whose range map includes this place are matched. Animals without a range map stay in the list as possible matches.":
   "Es passen nur Tiere, deren Verbreitungskarte diesen Ort enthält. Tiere ohne Verbreitungskarte bleiben als mögliche Treffer in der Liste.",
 # App icon picker
 "App Icon": "App-Symbol", "Could Not Change Icon": "Symbol konnte nicht geändert werden",
 "Icon photos from iNaturalist, dedicated to the public domain (CC0) by %@.":
   "Symbolfotos von iNaturalist, von %@ gemeinfrei (CC0) zur Verfügung gestellt.",
 "Lion": "Löwe", "Elephant": "Elefant", "Giraffe": "Giraffe", "Zebra": "Zebra", "Leopard": "Leopard",
 "Cheetah": "Gepard", "Rhino": "Nashorn", "Tiger": "Tiger", "Gorilla": "Gorilla",
 "Lilac-breasted Roller": "Gabelracke", "Meerkat": "Erdmännchen", "Hippo": "Flusspferd",
 # Offline photos sheet
 "Offline Photos": "Offline-Fotos", "Other Regions": "Andere Regionen", "On This Device": "Auf diesem Gerät",
 "Saves the **photos** and full Wikipedia articles of the animals in %@ on this device. Lists, range maps and characteristics work offline anyway.":
   "Speichert die **Fotos** und vollständigen Wikipedia-Artikel der Tiere in %@ auf diesem Gerät. Listen, Verbreitungskarten und Merkmale funktionieren ohnehin offline.",
 "Saves the **photos** and full Wikipedia articles of the animals living near %@ on this device. Lists, range maps and characteristics work offline anyway.":
   "Speichert die **Fotos** und vollständigen Wikipedia-Artikel der Tiere, die bei %@ leben, auf diesem Gerät. Listen, Verbreitungskarten und Merkmale funktionieren ohnehin offline.",
 "Use your position or a place on the map, e.g. your lodge, to save only the animals living there.":
   "Wähle deinen Standort oder einen Ort auf der Karte, z. B. deine Lodge, um nur die Tiere zu speichern, die dort leben.",
 "Large photos": "Große Fotos", "For animal pages; small ones are always saved.": "Für Tierseiten; kleine werden immer gespeichert.",
 "Download size": "Downloadgröße", "Photos to Save": "Zu speichernde Fotos",
 "Keep the app open while it downloads. Saved photos are skipped, so you can stop and continue later.":
   "Lass die App während des Downloads geöffnet. Bereits gespeicherte Fotos werden übersprungen, du kannst also anhalten und später weitermachen.",
 "Download Photos of %lld Animals": "Fotos von %lld Tieren laden",
 "Photos you have already viewed are saved too.": "Bereits angesehene Fotos sind ebenfalls gespeichert.",
 # Offline download
 "%@ downloaded": "%@ geladen",
 "%lld most observed": "Die %lld am häufigsten beobachteten", "All %lld animals": "Alle %lld Tiere",
 "Already saved": "Bereits gespeichert", "%lld of %lld": "%1$lld von %2$lld",
 "Saved %lld animals of %@.": "%1$lld Tiere aus %2$@ gespeichert.",
 "%lld could not be loaded. Try again with a better connection.": "%lld konnten nicht geladen werden. Versuche es mit einer besseren Verbindung erneut.",
 "Download stopped. Animals saved so far stay on the device.": "Download gestoppt. Bereits gespeicherte Tiere bleiben auf dem Gerät.",
 "Downloading %@…": "%@ wird geladen …", "%lld of %lld animals": "%1$lld von %2$lld Tieren",
 "Stop Download": "Download stoppen",
 "You can close this screen; the download continues while Animal Guide is open.":
   "Du kannst diese Ansicht schließen; der Download läuft weiter, solange Animal Guide geöffnet ist.",
 "Download a Region": "Region laden",
 "%@ is downloading. Wait until it is done or stop it there.": "%@ wird gerade geladen. Warte, bis es fertig ist, oder stoppe den Download dort.",
 "All %lld matching animals": "Alle %lld passenden Tiere",
 # Related and similar animals
 "Find Similar Animals": "Ähnliche Tiere finden", "Similar to %@": "Ähnlich wie %@",
 "Animals in %@ that look and live like this one, in the animal finder.":
   "Tiere in %@, die ähnlich aussehen und leben, in der Tierbestimmung.",
 "Tap a class, order or family to see its animals in %@.": "Tippe auf eine Klasse, Ordnung oder Familie, um ihre Tiere in %@ zu sehen.",
 "Shows the %lld animals of this group": "Zeigt die %lld Tiere dieser Gruppe",
 "Filled in with the features of %@. Animals that live in %@ are ranked by how well they match; change or remove features to widen the search.":
   "Ausgefüllt mit den Merkmalen von %1$@. Die Tiere, die in %2$@ leben, werden danach sortiert, wie gut sie passen; ändere oder entferne Merkmale, um die Suche zu erweitern.",
 # Widget
 "Life List Progress": "Fortschritt deiner Liste",
 "How many animals of your region you have seen, and the latest ones.": "Wie viele Tiere deiner Region du gesehen hast, und die neuesten.",
 "of %lld seen": "von %lld gesehen", "%lld of %lld seen": "%1$lld von %2$lld gesehen",
 "%lld animal seen": "%lld Tier gesehen", "%lld animals seen": "%lld Tiere gesehen",
 "Animals you mark as seen appear here.": "Tiere, die du als gesehen markierst, erscheinen hier.",
 # Tags
 "Tags": "Tags", "Wishlist": "Wunschliste", "No tags": "Keine Tags", "Add Tag": "Tag hinzufügen",
 "Add to Wishlist": "Auf die Wunschliste", "Remove from Wishlist": "Von der Wunschliste entfernen",
 "Tags group any animals, seen or not: plan a trip, collect favourites or keep a list for a friend.":
   "Tags fassen beliebige Tiere zusammen, gesehen oder nicht: plane eine Reise, sammle Lieblinge oder führe eine Liste für Freunde.",
 "New Tag": "Neuer Tag", "Edit Tag": "Tag bearbeiten", "Tag Name": "Name des Tags", "Colour": "Farbe",
 "Symbol": "Symbol", "Delete Tag": "Tag löschen", "Delete this tag?": "Diesen Tag löschen?", "Delete": "Löschen",
 "The animals stay on your life list; only the tag is removed.": "Die Tiere bleiben auf deiner Liste; nur der Tag wird entfernt.",
 "Add animals from their page with the Tags button, or with a long press on an animal in a list.":
   "Füge Tiere auf ihrer Seite über „Tags“ hinzu oder mit langem Drücken auf ein Tier in einer Liste.",
 "All Seen": "Alle gesehen", "You have seen every animal with this tag.": "Du hast jedes Tier mit diesem Tag gesehen.",
 "Options": "Optionen", "Mint": "Mint", "Teal": "Petrol", "Indigo": "Indigo",
 # Sighting notes and photos
 "Notes": "Notizen", "What did you see? e.g. two cubs crossing the road at dawn":
   "Was hast du gesehen? z. B. zwei Junge, die im Morgengrauen die Straße überqueren",
 "Photo": "Foto", "Add Photos": "Fotos hinzufügen", "Adding Photos…": "Fotos werden hinzugefügt …",
 "Shows the photo full screen": "Zeigt das Foto im Vollbild", "Edit Tags": "Tags bearbeiten", "Removes the animal from your life list": "Entfernt das Tier aus deiner Liste", "Add a sighting?": "Sichtung hinzufügen?", "Add Current Date & Location": "Heutiges Datum & aktuellen Ort hinzufügen",
 "Set Date & Location…": "Datum & Ort festlegen …", "Add Sighting": "Sichtung hinzufügen", "Similar": "Ähnliche",
 "On your life list": "Auf deiner Liste", "Records another sighting": "Erfasst eine weitere Sichtung", "Adds the animal to your life list": "Fügt das Tier zu deiner Liste hinzu", "Keep Empty": "Leer lassen",
 "Clear All": "Zurücksetzen", "Clear All Filters": "Alle Filter zurücksetzen", "Not seen": "Nicht gesehen",
 "With common name": "Mit Trivialnamen", "Recently Seen": "Zuletzt gesehen", "%lld new": "%lld neu", "Adjust Features": "Merkmale anpassen", "Similar to %@": "Ähnlich wie %@", "Most Similar": "Am ähnlichsten", "Remove Photo": "Foto entfernen", "+%lld": "+%lld",
 "Photos are stored with your life list and sync through iCloud. The date and position of a photo fill in an empty date or location.":
   "Fotos werden mit deiner Liste gespeichert und über iCloud abgeglichen. Datum und Position eines Fotos füllen ein leeres Datum oder einen leeren Ort aus.",
 # Introduction
 "Show Introduction": "Einführung zeigen", "Continue": "Weiter", "Get Started": "Los geht’s", "Skip": "Überspringen",
 "Welcome to Animal Guide": "Willkommen bei Animal Guide",
 "Your companion on safari and wherever you look for wildlife: which animals live where, which ones you have seen, and what you just saw.":
   "Dein Begleiter auf Safari und überall, wo du Tiere suchst: welche Tiere wo leben, welche du schon gesehen hast und was du gerade gesehen hast.",
 "Explore Any Region": "Entdecke jede Region",
 "Choose one or more countries or regions, e.g. Kenya and Tanzania for one trip.":
   "Wähle ein oder mehrere Länder oder Regionen, z. B. Kenia und Tansania für eine Reise.",
 "Browse mammals, birds, reptiles and more, the most observed first":
   "Stöbere durch Säugetiere, Vögel, Reptilien und mehr, die am häufigsten beobachteten zuerst",
 "Find endemic animals that live nowhere else": "Finde endemische Tiere, die nirgendwo sonst leben",
 "Show only the animals living where you are": "Zeige nur die Tiere, die dort leben, wo du bist",
 "What Was That?": "Was war das?",
 "Identify an Animal narrows the region's animals down by what you remember.":
   "„Tier bestimmen“ grenzt die Tiere der Region nach dem ein, woran du dich erinnerst.",
 "Where you saw it": "Wo du es gesehen hast", "Size, colours and pattern": "Größe, Farben und Muster",
 "Landscape and time of day": "Landschaft und Tageszeit",
 "Your Life List": "Deine Liste", "One list of every animal you have ever seen.": "Eine Liste aller Tiere, die du je gesehen hast.",
 "Tap the circle next to an animal to mark it as seen": "Tippe auf den Kreis neben einem Tier, um es als gesehen zu markieren",
 "Add date, place, notes and photos to each sighting": "Ergänze jede Sichtung um Datum, Ort, Notizen und Fotos",
 "Group animals with tags, like your wishlist": "Gruppiere Tiere mit Tags, etwa auf deiner Wunschliste",
 "Ready for the Trip": "Bereit für die Reise",
 "Animal lists, range maps and characteristics are on your device and work without a connection.":
   "Tierlisten, Verbreitungskarten und Merkmale sind auf deinem Gerät und funktionieren ohne Verbindung.",
 "iCloud Sync": "iCloud-Sync", "Off": "Aus", "Waiting…": "Warten …", "Syncing…": "Wird abgeglichen …",
 "Synced %@": "Abgeglichen %@", "Unknown error": "Unbekannter Fehler",
 "Download photos for offline use before you leave": "Lade Fotos vor der Abreise für die Offline-Nutzung",
 "Your life list syncs through iCloud": "Deine Liste wird über iCloud abgeglichen",
 "Add the widget to follow your progress": "Füge das Widget hinzu, um deinen Fortschritt zu sehen",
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
 "%lld seen": ("%lld seen", "%lld seen", "%lld gesehen", "%lld gesehen"),
 "%lld days": ("%lld day", "%lld days", "%lld Tag", "%lld Tage"),
 "%lld months": ("%lld month", "%lld months", "%lld Monat", "%lld Monate"),
 "%lld years": ("%lld year", "%lld years", "%lld Jahr", "%lld Jahre"),
 "Showing %lld of %lld matches. Refine your search to see more.": None,
 "Show All %lld Animals": ("Show %lld Animal", "Show All %lld Animals", "%lld Tier zeigen", "Alle %lld Tiere zeigen"),
 "Show %lld Animals": ("Show %lld Animal", "Show %lld Animals", "%lld Tier zeigen", "%lld Tiere zeigen"),
 "Show %lld Matches": ("Show %lld Match", "Show %lld Matches", "%lld Treffer zeigen", "%lld Treffer zeigen"),
 "%lld animals with a range map here": ("%lld animal with a range map here", "%lld animals with a range map here",
                                         "%lld Tier mit Verbreitungskarte hier", "%lld Tiere mit Verbreitungskarte hier"),
 "%lld best matches": ("%lld best match", "%lld best matches", "%lld bester Treffer", "%lld beste Treffer"),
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

# The widget extension has its own catalog with just its strings.
widget_keys = ["Life List Progress", "How many animals of your region you have seen, and the latest ones.",
               "of %lld seen", "%lld of %lld seen", "animal seen", "animals seen", "%lld animal seen",
               "%lld animals seen", "Animals you mark as seen appear here.", "Life List"]
if len(sys.argv) > 2:
    json.dump({"sourceLanguage": "en", "strings": {k: strings[k] for k in sorted(widget_keys)}, "version": "1.0"},
              open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    print(len(widget_keys), "widget strings")
