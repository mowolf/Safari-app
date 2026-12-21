import Foundation
import SwiftData
@testable import AnimalGuide

/// A catalog animal with only the fields a test cares about.
func makeAnimal(_ id: Int, _ scientificName: String = "Species", group: AnimalGroup = .mammals,
                className: String? = nil, order: String? = nil, family: String? = nil, genus: String? = nil,
                observations: Int = 0, endemicIn: [String] = []) -> Animal {
    var animal = Animal(id: id, scientificName: scientificName, localName: nil, englishName: nil, rank: "species",
                        group: group, phylum: nil, className: className, order: order, family: family,
                        genus: genus, countryCount: 1)
    animal.regionObservationCount = observations
    animal.endemicRegionIDs = endemicIn
    return animal
}

/// An in-memory life list with the app's schema.
@MainActor
func makeLifeListContext() throws -> ModelContext {
    let schema = Schema([SeenAnimal.self, Sighting.self, SightingPhoto.self, AnimalTag.self, TagMembership.self])
    let container = try ModelContainer(for: schema, configurations: ModelConfiguration(
        schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    return ModelContext(container)
}

/// A date with whole seconds (the archive stores ISO 8601 dates to the second).
func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(1_750_000_000 + seconds)) }

/// The bundled animal catalog, opened once for every test that needs it.
@MainActor
enum BundledCatalog {
    private static var loaded: AnimalLibrary?

    static func library() async throws -> AnimalLibrary {
        if let loaded { return loaded }
        let library = AnimalLibrary()
        await library.load()
        guard case .ready = library.state else {
            throw CatalogUnavailable()
        }
        loaded = library
        return library
    }

    struct CatalogUnavailable: Error {}
}
