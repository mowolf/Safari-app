import Foundation
import SwiftData
import Testing
@testable import AnimalGuide

@Suite("List filters")
struct BrowseTraitFiltersTests {
    private func traits(_ build: (inout AnimalTraits) -> Void) -> AnimalTraits {
        var traits = AnimalTraits()
        build(&traits)
        return traits
    }

    @Test("Without choices every animal matches, even without data")
    func emptyMatchesAll() {
        #expect(BrowseTraitFilters().matches(group: .birds, traits: nil))
    }

    @Test("With a choice, an animal without data is hidden (known matches only)")
    func missingDataHidden() {
        let filters = BrowseTraitFilters(colors: [.red])
        #expect(!filters.matches(group: .birds, traits: nil))
        #expect(!filters.matches(group: .birds, traits: AnimalTraits()))
    }

    @Test("Several choices of one kind match any of them; different kinds combine")
    func anyWithinAllAcross() {
        let robin = traits { $0.colors = [.orange, .brown]; $0.activity = [.day] }
        #expect(BrowseTraitFilters(colors: [.red, .orange]).matches(group: .birds, traits: robin))
        #expect(!BrowseTraitFilters(colors: [.red, .blue]).matches(group: .birds, traits: robin))
        #expect(BrowseTraitFilters(colors: [.orange], activities: [.day]).matches(group: .birds, traits: robin))
        #expect(!BrowseTraitFilters(colors: [.orange], activities: [.night]).matches(group: .birds, traits: robin))
    }

    @Test("Size is the class within the animal's group")
    func size() {
        let heavy = traits { $0.massGrams = 2_000 }   // a large bird, a small mammal
        #expect(BrowseTraitFilters(size: .large).matches(group: .birds, traits: heavy))
        #expect(!BrowseTraitFilters(size: .large).matches(group: .mammals, traits: heavy))
        #expect(BrowseTraitFilters(size: .small).matches(group: .mammals, traits: heavy))
    }

    @Test("Landscapes come from habitats or biomes covering at least 10 % of the range")
    func landscapes() {
        let savannaAnimal = traits { $0.biomes = [BiomeShare(biome: .savanna, percent: 80),
                                                  BiomeShare(biome: .tropicalForest, percent: 5)] }
        #expect(BrowseTraitFilters(landscapes: [.grassland]).matches(group: .mammals, traits: savannaAnimal))
        #expect(!BrowseTraitFilters(landscapes: [.forest]).matches(group: .mammals, traits: savannaAnimal))
        let reefFish = traits { $0.habitats = [.reef] }
        #expect(BrowseTraitFilters(landscapes: [.sea]).matches(group: .fish, traits: reefFish))
    }

    @Test("Lifestyle filters see burrowers as ground animals and birds as flying")
    func lifestyle() {
        let mole = traits { $0.lifestyle = [.underground] }
        #expect(BrowseTraitFilters(lifestyles: [.ground]).matches(group: .mammals, traits: mole))
        let bird = traits { $0.colors = [.black] }
        #expect(BrowseTraitFilters(lifestyles: [.air]).matches(group: .birds, traits: bird))
        #expect(!BrowseTraitFilters(lifestyles: [.air]).matches(group: .mammals, traits: bird))
    }

    @Test("Patterns must be among the animal's patterns")
    func patterns() {
        let zebra = traits { $0.patterns = [.stripes] }
        #expect(BrowseTraitFilters(patterns: [.stripes, .spots]).matches(group: .mammals, traits: zebra))
        #expect(!BrowseTraitFilters(patterns: [.spots]).matches(group: .mammals, traits: zebra))
    }
}

@Suite("Life list filters")
@MainActor
struct LifeListFiltersTests {
    @Test("Choosing a higher rank clears the ranks below it")
    func hierarchy() {
        var filters = LifeListFilters()
        filters.selectGroup(.mammals)
        filters.selectClass("Mammalia")
        filters.selectOrder("Carnivora")
        filters.family = "Felidae"
        filters.selectOrder("Primates")
        #expect(filters.family == nil && filters.order == "Primates" && filters.className == "Mammalia")
        filters.selectGroup(.birds)
        #expect(filters.group == .birds && filters.className == nil && filters.order == nil && filters.family == nil)
        filters.selectGroup(nil)
        #expect(filters.isEmpty)
    }

    @Test("Taxonomy, tag, traits and country filters combine")
    func matches() throws {
        let context = try makeLifeListContext()
        let lion = SeenAnimal(taxonID: 41964, scientificName: "Panthera leo", commonName: "Lion",
                              groupRawValue: AnimalGroup.mammals.rawValue, seenAt: date(0))
        let heron = SeenAnimal(taxonID: 4954, scientificName: "Ardea cinerea", commonName: nil,
                               groupRawValue: AnimalGroup.birds.rawValue, seenAt: date(1))
        let tag = AnimalTag(name: "Big Five", symbol: "star", color: .red)
        context.insert(lion)
        context.insert(heron)
        context.insert(tag)
        try context.save()

        var lionTraits = AnimalTraits()
        lionTraits.colors = [.brown]
        let catalog = LifeListFilterCatalog(
            taxonomyByID: [41964: AnimalTaxonomy(group: .mammals, className: "Mammalia", order: "Carnivora",
                                                 family: "Felidae")],
            traitsByID: [41964: lionTraits],
            countriesByID: [41964: ["KE", "TZ"], 4954: ["DE"]])
        let lionItem = LifeListFilterItem(record: lion, tagIDs: [tag.persistentModelID])
        let heronItem = LifeListFilterItem(record: heron, tagIDs: [])

        func matching(_ filters: LifeListFilters) -> [Int] {
            [lionItem, heronItem].filter { filters.matches($0, catalog: catalog, pinnedRange: nil) }
                .map(\.record.taxonID)
        }
        #expect(matching(LifeListFilters()) == [41964, 4954])
        #expect(matching(LifeListFilters(order: "Carnivora")) == [41964])
        // The heron has no catalog taxonomy: its group comes from the record.
        #expect(matching(LifeListFilters(group: .birds)) == [4954])
        #expect(matching(LifeListFilters(tagID: tag.persistentModelID)) == [41964])
        #expect(matching(LifeListFilters(traits: BrowseTraitFilters(colors: [.brown]))) == [41964])
        #expect(matching(LifeListFilters(location: LifeListRangeFilter(country: "DE"))) == [4954])
        #expect(matching(LifeListFilters(location: LifeListRangeFilter(country: "DE"), group: .mammals)).isEmpty)
    }

    @Test("A pinned point matches only the animals of the lookup for that same point")
    func pinnedPoint() {
        let point = GeoPoint(latitude: 52.5, longitude: 13.4)
        let other = GeoPoint(latitude: 48.1, longitude: 11.6)
        let filter = LifeListRangeFilter(point: point)
        #expect(filter.matches(taxonID: 1, countries: [], pinnedRange: LifeListRangeResult(point: point, taxonIDs: [1])))
        #expect(!filter.matches(taxonID: 2, countries: [], pinnedRange: LifeListRangeResult(point: point, taxonIDs: [1])))
        // A stale lookup for another point, a failed lookup and a missing one match nothing.
        #expect(!filter.matches(taxonID: 1, countries: [], pinnedRange: LifeListRangeResult(point: other, taxonIDs: [1])))
        #expect(!filter.matches(taxonID: 1, countries: [], pinnedRange: LifeListRangeResult(point: point, taxonIDs: nil)))
        #expect(!filter.matches(taxonID: 1, countries: [], pinnedRange: nil))
        #expect(LifeListRangeFilter().matches(taxonID: 1, countries: [], pinnedRange: nil))
    }
}

@Suite("Photo identification")
struct PhotoIdentificationTests {
    private typealias Evidence = PhotoIdentification.Evidence

    private func score(_ evidence: Evidence) -> Float {
        PhotoIdentification.score(evidence, weights: .init())
    }

    @Test("Of two look-alikes, the one common in the country wins over the one common elsewhere")
    func countryCounts() {
        let local = Evidence(cosine: 0.7, worldwide: 500, inCountry: 400, livesInCountry: true)
        let foreign = Evidence(cosine: 0.7, worldwide: 90_000, inCountry: 3, livesInCountry: true)
        #expect(score(local) > score(foreign))
        // Without a place, only the worldwide count is known.
        #expect(score(Evidence(cosine: 0.7, worldwide: 500)) < score(Evidence(cosine: 0.7, worldwide: 90_000)))
    }

    @Test("Nearby sightings count more than the country's")
    func nearby() {
        let near = Evidence(cosine: 0.7, inCountry: 50, livesInCountry: true, nearby: 40)
        let far = Evidence(cosine: 0.7, inCountry: 5_000, livesInCountry: true, nearby: 0)
        #expect(score(near) > score(far))
    }

    @Test("Species from elsewhere rank lower, but a clear look still wins")
    func location() {
        let here = Evidence(cosine: 0.7, inCountry: 0, livesInCountry: true, inRange: true)
        let outside = Evidence(cosine: 0.7, inCountry: 0, livesInCountry: true, inRange: false)
        let abroad = Evidence(cosine: 0.7, inCountry: 0, livesInCountry: false, inRange: false)
        #expect(score(here) > score(outside) && score(outside) > score(abroad))
        #expect(score(Evidence(cosine: 0.8, inCountry: 0, livesInCountry: false)) > score(here))
    }

    @Test("Counts around the point replace the country's, and share with the nearby ones")
    func localCounts() {
        let weights = PhotoIdentification.Weights()
        let common = Evidence(cosine: 0.7, worldwide: 10, inCountry: 5, livesInCountry: true, local: 200)
        let elsewhere = Evidence(cosine: 0.7, worldwide: 90_000, inCountry: 9_000, livesInCountry: true, local: 2)
        #expect(score(common) > score(elsewhere))
        var online = common
        online.nearby = 200
        // Half of each: the same count from both sources scores like one of them.
        #expect(abs(score(online) - score(common)) < 0.01)
        #expect(weights.localWithNearby + weights.nearbyWithLocal == weights.local)
    }

    @Test("The bundled counts know what is seen where")
    func bundledCounts() async throws {
        let lion = 41964, blackbird = 12716
        let mara = try #require(await LocalCounts.shared.counts(at: GeoPoint(latitude: -1.5, longitude: 35.1)))
        let berlin = try #require(await LocalCounts.shared.counts(at: GeoPoint(latitude: 52.52, longitude: 13.40)))
        #expect(mara[lion, default: 0] > 100)
        #expect(berlin[lion] == nil)
        #expect(berlin[blackbird, default: 0] > 100)
        // Corners of the world stay within the grid.
        _ = await LocalCounts.shared.counts(at: GeoPoint(latitude: 90, longitude: 180))
        _ = await LocalCounts.shared.counts(at: GeoPoint(latitude: -90, longitude: -180))
    }

    @Test("Countries are found without a connection", arguments: [
        (52.52, 13.40, "DE"), (-1.40, 35.00, "KE"), (-29.50, 28.20, "LS"), (47.27, 11.39, "AT"),
    ])
    func country(latitude: Double, longitude: Double, code: String) async {
        #expect(await CountryShapes.shared.code(at: GeoPoint(latitude: latitude, longitude: longitude)) == code)
        #expect(await CountryShapes.shared.code(at: GeoPoint(latitude: 30, longitude: -40)) == nil)
    }

    private func result(_ id: Int, probability: Double, cosine: Float) -> PhotoIdentification.Result {
        PhotoIdentification.Result(taxonID: id, kingdom: .animals, probability: probability, cosine: cosine,
                                   inRange: nil, inCountry: nil, nearbyObservations: nil)
    }

    @Test("No results are no clear match")
    func empty() {
        #expect(!PhotoIdentification.isClearMatch([]))
    }

    @Test("A confident top suggestion is a clear match")
    func probability() {
        #expect(PhotoIdentification.isClearMatch([result(1, probability: 0.35, cosine: 0.5)]))
        #expect(!PhotoIdentification.isClearMatch([result(1, probability: 0.34, cosine: 0.5)]))
    }

    @Test("A strong visual match anywhere in the list is a clear match")
    func cosine() {
        #expect(PhotoIdentification.isClearMatch([result(1, probability: 0.1, cosine: 0.79)]))
        // Re-ranking by place can move the best visual match down; it still counts.
        #expect(PhotoIdentification.isClearMatch([result(1, probability: 0.2, cosine: 0.6),
                                                  result(2, probability: 0.1, cosine: 0.85)]))
        #expect(!PhotoIdentification.isClearMatch([result(1, probability: 0.2, cosine: 0.78),
                                                   result(2, probability: 0.1, cosine: 0.7)]))
    }

    @Test("Only the top suggestion's probability counts")
    func onlyTopProbability() {
        #expect(!PhotoIdentification.isClearMatch([result(1, probability: 0.2, cosine: 0.5),
                                                   result(2, probability: 0.5, cosine: 0.5)]))
    }
}

@Suite("Photo picker and shared photos")
struct PhotoPickerTests {
    @Test("Animals and plants are told apart")
    func contents() {
        #expect(NaturePhotoFilter.contents(of: [("bird", 0.2), ("tree", 0.3)]) == .init(animals: true, plants: false))
        #expect(NaturePhotoFilter.contents(of: [("foliage", 0.9)]) == .init(animals: false, plants: true))
        #expect(NaturePhotoFilter.contents(of: [("bee", 0.5), ("flower", 0.5)]) == .init(animals: true, plants: true))
        #expect(NaturePhotoFilter.contents(of: [("car", 1), ("bird", 0.1)]) == .init(animals: false, plants: false))
    }

    @Test("A shared photo is read and its copy in the inbox deleted")
    func sharedPhoto() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "\(UUID())/Inbox")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "photo.jpg")
        try Data([1, 2, 3]).write(to: file)
        #expect(SharedPhoto(url: file)?.data == Data([1, 2, 3]))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(SharedPhoto(url: file) == nil)
    }

    @Test("The share extension's inbox holds the latest photo until it is read")
    func inbox() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "\(UUID())/Inbox")
        #expect(SharedPhotoInbox.waiting(in: folder) == nil)
        #expect(!SharedPhotoInbox.save(Data([1]), in: nil))
        #expect(SharedPhotoInbox.save(Data([1]), in: folder))
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jpg")
        try Data([2]).write(to: file)
        #expect(SharedPhotoInbox.save(file, in: folder))
        let waiting = try #require(SharedPhotoInbox.waiting(in: folder))
        #expect(SharedPhoto(url: waiting)?.data == Data([2]))
        #expect(SharedPhotoInbox.waiting(in: folder) == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }
}

@Suite("Clock times")
struct ClockTimeTests {
    @Test("The local time is read from photos and exports", arguments: [
        ("2026:08:03 07:45:10", 465), ("07:45 PM", 1185), ("12:05 AM", 5), ("12:05 pm", 725),
        ("Sat May 25 2019 10:31:41 GMT-0400 (EDT)", 631), ("2019-05-25T10:31:41-04:00", 631),
        ("2019/05/25 6:02 PM CEST", 1082),
    ])
    func read(text: String, minutes: Int) {
        #expect(ClockTime.minutes(in: text) == minutes)
    }

    @Test("Text without a time gives none", arguments: ["2019-05-25", "", "25:10", "2026:08:03"])
    func none(text: String) {
        #expect(ClockTime.minutes(in: text) == nil)
    }
}

@Suite("Catalog search index")
struct CatalogIndexTests {
    private func matches(_ name: String, _ query: String, vocabulary names: [String] = []) -> Bool {
        let vocabulary = CatalogIndex.vocabulary(names.map(CatalogIndex.folded))
        return CatalogIndex.matches(CatalogIndex.folded(name), CatalogIndex.queryWords(query), vocabulary: vocabulary)
    }

    @Test("Folding ignores case, accents and width")
    func folding() {
        #expect(CatalogIndex.folded("Éléphant") == CatalogIndex.folded("elephant"))
        #expect(CatalogIndex.folded("ＡＢＣ") == CatalogIndex.folded("abc"))
        #expect(CatalogIndex.queryWords("  Grey   Heron ") == [CatalogIndex.folded("grey"), CatalogIndex.folded("heron")])
    }

    @Test("A word matches at the start of a word")
    func wordStart() {
        #expect(matches("Eselspinguin Pygoscelis papua", "esel"))
        #expect(matches("Grey Heron Ardea cinerea", "her"))
        #expect(!matches("Grey Heron Ardea cinerea", "eron"))
    }

    @Test("Every query word has to match")
    func allWords() {
        #expect(matches("Grey Heron Ardea cinerea", "heron grey"))
        #expect(!matches("Grey Heron Ardea cinerea", "heron purple"))
    }

    @Test("A word matches as the last part of a compound name")
    func compounds() {
        let vocabulary = ["Esel", "Wildesel", "Ziesel", "Kaukasusziesel"]
        #expect(matches("Wildesel", "esel", vocabulary: vocabulary))
        #expect(matches("Tibetwildesel", "esel", vocabulary: vocabulary))
        // A Kaukasusziesel ends in the known name "Ziesel", so it is no Esel.
        #expect(!matches("Kaukasusziesel", "esel", vocabulary: vocabulary))
        #expect(matches("Kaukasusziesel", "ziesel", vocabulary: vocabulary))
        // Without a known name, the first part needs three letters: a Ziesel is no Esel.
        #expect(!matches("Ziesel", "esel"))
        // Short words never match inside a compound.
        #expect(!matches("Wildesel", "el", vocabulary: vocabulary))
    }

    @Test("The vocabulary holds words of three letters or more")
    func vocabulary() {
        let words = CatalogIndex.vocabulary([CatalogIndex.folded("Ox Elk Grey-Heron")])
        #expect(words == Set(["elk", "grey", "heron"].map(CatalogIndex.folded)))
    }

    @Test("Search keys hold names, taxonomy and other names")
    func searchKeys() throws {
        let animal = makeAnimal(1, "Corvus corone", group: .birds, order: "Passeriformes", family: "Corvidae")
        let keys = CatalogIndex.searchKeys([animal], nameVariants: [1: "Aaskrähe"])
        let key = try #require(keys[1])
        let vocabulary = CatalogIndex.vocabulary(keys.values)
        for query in ["corvus", "corvidae", "passeriformes", "aaskrahe", "krähe"] {
            #expect(CatalogIndex.matches(key, CatalogIndex.queryWords(query), vocabulary: vocabulary), "\(query)")
        }
    }

    @Test("Sort positions by common name and by scientific name")
    func ranks() {
        let animals = [
            Animal(id: 1, scientificName: "Zebra b", localName: "Ape", englishName: nil, rank: nil, group: .mammals,
                   phylum: nil, className: nil, order: nil, family: nil, genus: nil, countryCount: 0),
            Animal(id: 2, scientificName: "Alpha a", localName: nil, englishName: "zebu", rank: nil, group: .mammals,
                   phylum: nil, className: nil, order: nil, family: nil, genus: nil, countryCount: 0),
            Animal(id: 3, scientificName: "Mid c", localName: nil, englishName: nil, rank: nil, group: .mammals,
                   phylum: nil, className: nil, order: nil, family: nil, genus: nil, countryCount: 0),
        ]
        // Display names: "Ape", "zebu", "Mid c" (no common name).
        #expect(CatalogIndex.nameRanks(animals) == [1: 0, 3: 1, 2: 2])
        #expect(CatalogIndex.scientificRanks(animals) == [2: 0, 3: 1, 1: 2])
    }

    @Test("Substring search on folded text")
    func contains() {
        #expect(CatalogIndex.contains(CatalogIndex.folded("Panthera leo"), CatalogIndex.folded("THERA")))
        #expect(!CatalogIndex.contains(CatalogIndex.folded("Leo"), CatalogIndex.folded("Leopard")))
        #expect(CatalogIndex.contains(CatalogIndex.folded("Leo"), []))
    }
}
