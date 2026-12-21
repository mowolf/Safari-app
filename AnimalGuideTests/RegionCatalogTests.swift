import Foundation
import Testing
@testable import AnimalGuide

/// These tests open the bundled catalog (the test host is the app).
@Suite("Selected regions", .serialized)
@MainActor
struct RegionCatalogTests {
    private func region(_ library: AnimalLibrary, _ id: String) throws -> Region {
        try #require(library.regionsByID[id], "\(id) is missing from the catalog")
    }

    @Test("Display names of a selection")
    func displayName() throws {
        let kenya = Region(id: "country:KE", kind: .country, name: "Kenya", isoCode: "KE", parentID: nil, taxonCount: 0)
        let tanzania = Region(id: "country:TZ", kind: .country, name: "Tanzania", isoCode: "TZ", parentID: nil,
                              taxonCount: 0)
        let uganda = Region(id: "country:UG", kind: .country, name: "Uganda", isoCode: "UG", parentID: nil,
                            taxonCount: 0)
        #expect(RegionCatalog.displayName(for: []) == "")
        #expect(RegionCatalog.displayName(for: [kenya]) == kenya.displayName)
        #expect(RegionCatalog.displayName(for: [kenya, tanzania]) == "\(kenya.displayName) & \(tanzania.displayName)")
        #expect(RegionCatalog.displayName(for: [kenya, tanzania, uganda]) == "\(kenya.displayName) +2")
        #expect(Region.flag(forISOCode: "ke") == "🇰🇪")
        #expect(Region.flag(forISOCode: "KEN") == nil)
    }

    @Test("Regions inside another selected region are dropped")
    func withoutNested() async throws {
        let library = try await BundledCatalog.library()
        let kenya = try region(library, "country:KE")
        let tanzania = try region(library, "country:TZ")
        let germany = try region(library, "country:DE")
        let eastAfrica = try region(library, "subregion:eastern-africa")
        let africa = try region(library, "continent:africa")
        #expect(library.withoutNested([kenya, tanzania, germany]).map(\.id) == [kenya.id, tanzania.id, germany.id])
        #expect(library.withoutNested([kenya, eastAfrica, germany]).map(\.id) == [eastAfrica.id, germany.id])
        // Two levels up.
        #expect(library.withoutNested([africa, tanzania]).map(\.id) == [africa.id])
        let world = try region(library, Region.worldID)
        #expect(library.withoutNested([world, kenya, africa]).map(\.id) == [world.id])
    }

    @Test("Several regions merge: each animal once, observations added up, most observed first")
    func mergesRegions() async throws {
        let library = try await BundledCatalog.library()
        let kenya = try region(library, "country:KE")
        let tanzania = try region(library, "country:TZ")
        let inKenya = try await library.animals(in: kenya)
        let inTanzania = try await library.animals(in: tanzania)
        #expect(!inKenya.isEmpty && !inTanzania.isEmpty)

        let catalog = RegionCatalog(regions: [kenya, tanzania])
        await catalog.load(using: library)
        #expect(catalog.loadError == nil)
        #expect(!catalog.isLoading)

        let kenyaByID = Dictionary(inKenya.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tanzaniaByID = Dictionary(inTanzania.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = catalog.animals.map(\.id)
        #expect(ids.count == Set(ids).count, "an animal is listed twice")
        #expect(Set(ids) == Set(kenyaByID.keys).union(tanzaniaByID.keys))

        let shared = Set(kenyaByID.keys).intersection(tanzaniaByID.keys)
        #expect(!shared.isEmpty)
        for animal in catalog.animals where shared.contains(animal.id) {
            let expected = kenyaByID[animal.id]!.regionObservationCount + tanzaniaByID[animal.id]!.regionObservationCount
            #expect(animal.regionObservationCount == expected, "\(animal.scientificName)")
        }
        // Most observed in the selection first.
        let counts = catalog.animals.map(\.regionObservationCount)
        #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 >= $1 })

        #expect(catalog.groupCounts.values.reduce(0, +) == catalog.animals.count)
    }

    @Test("Endemic animals of any selected region count as endemic to the selection")
    func endemicToSelection() async throws {
        let library = try await BundledCatalog.library()
        let kenya = try region(library, "country:KE")
        let tanzania = try region(library, "country:TZ")
        let catalog = RegionCatalog(regions: [kenya, tanzania])
        await catalog.load(using: library)

        let selection: Set<String> = [kenya.id, tanzania.id]
        let endemic = catalog.animals.filter { !selection.isDisjoint(with: $0.endemicRegionIDs) }
        #expect(catalog.endemicCount == endemic.count)
        #expect(endemic.contains { $0.endemicRegionIDs.contains(tanzania.id) })
        #expect(endemic.allSatisfy(catalog.isEndemic))
        // An animal endemic to Eastern Africa as a whole is not endemic to Kenya and Tanzania.
        let isEndemicElsewhere = makeAnimal(1, endemicIn: ["subregion:eastern-africa"])
        #expect(!catalog.isEndemic(isEndemicElsewhere))
        #expect(catalog.isEndemic(makeAnimal(2, endemicIn: ["country:TZ", "subregion:eastern-africa"])))

        catalog.endemicOnly = true
        #expect(catalog.animals(in: .root).map(\.id) == endemic.map(\.id))
    }

    @Test("The search finds animals by name in the merged selection")
    func search() async throws {
        let library = try await BundledCatalog.library()
        let catalog = RegionCatalog(regions: [try region(library, "country:KE"), try region(library, "country:TZ")])
        await catalog.load(using: library)
        let matches = catalog.searchMatcher("Loxodonta africana")
        let found = catalog.animals.filter(matches).map(\.id)
        #expect(found.contains(43694))
        #expect(!catalog.animals.filter(catalog.searchMatcher("Loxodonta zzz")).contains { $0.id == 43694 })
    }
}

@Suite("Observation CSV matching", .serialized)
@MainActor
struct ObservationCSVMatchingTests {
    @Test("Known IDs and exact scientific names become sightings; the rest stays unidentified")
    func archive() async throws {
        let library = try await BundledCatalog.library()
        let csv = "Submission ID,Common Name,Scientific Name,Date,Location,Latitude,Longitude,State/Province,Species Comments\n"
            + "S1,Grey Heron,Ardea cinerea,2026-06-02,Lake,48,11,DE-BY,Hunting\n"
            + "S1,Grey Heron,ardea cinerea,2026-06-03,Lake,48,11,DE-BY,\n"
            + "S2,Mystery bird,Notavalid speciesname,2026-06-02,Lake,48,11,DE-BY,Small\n"
        let parsed = try ObservationCSV(data: Data(csv.utf8))
        let archive = try await parsed.archive(using: library, skipping: [])
        #expect(archive.animals.map(\.taxonID) == [4954])
        let heron = try #require(archive.animals.first)
        #expect(heron.sightings.count == 2)
        #expect(heron.seenAt == heron.sightings.compactMap(\.date).min())
        #expect(heron.sightings.allSatisfy { $0.countryCode == "DE" })

        let drafts = try #require(archive.unidentifiedSightings)
        #expect(drafts.count == 1)
        // The source's name is kept in the notes, ahead of the user's comment.
        let notes = try #require(drafts.first?.notes)
        #expect(notes.contains("Mystery bird"))
        #expect(notes.hasSuffix("\nSmall"))

        // Observations imported before are skipped.
        let again = try await parsed.archive(using: library, skipping: Set(parsed.observations.map(\.id)))
        #expect(again.animals.isEmpty && again.unidentifiedSightings?.isEmpty == true)
    }

    @Test("An iNaturalist taxon ID is matched directly")
    func iNaturalistTaxonID() async throws {
        let library = try await BundledCatalog.library()
        let parsed = try ObservationCSV(data: Data("id,taxon_id,observed_on,scientific_name\n1,43694,2026-01-05,Wrong name\n".utf8))
        let archive = try await parsed.archive(using: library, skipping: [])
        #expect(archive.animals.map(\.taxonID) == [43694])
        #expect(archive.animals.first?.scientificName == "Loxodonta africana")
    }
}
