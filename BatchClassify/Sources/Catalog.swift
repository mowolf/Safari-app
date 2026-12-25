import CoreLocation
import Foundation
import MapKit

// The app's `AnimalLibrary`, `GeoPoint` and `LocationLookup` live in files full of iOS views;
// these are the small parts of them that the shared identification code
// (`PhotoIdentification`) uses.

/// A position on Earth (WGS 84).
struct GeoPoint: Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    /// "1.40612° S, 35.01234° E"
    var formatted: String {
        func part(_ value: Double, _ positive: String, _ negative: String) -> String {
            "\(abs(value).formatted(.number.precision(.fractionLength(5))))° \(value >= 0 ? positive : negative)"
        }
        return "\(part(latitude, "N", "S")), \(part(longitude, "E", "W"))"
    }
}

enum LocationLookup {
    struct Place: Sendable {
        var countryCode: String?
        var name: String?
    }

    /// Country and town at a position, via Apple's reverse geocoder; nil after `timeout`
    /// (it can hang instead of failing when it throttles).
    static func place(at point: GeoPoint, timeout: Duration = .seconds(6)) async -> Place? {
        await withTaskGroup(of: Place?.self) { group in
            group.addTask {
                let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
                guard let request = MKReverseGeocodingRequest(location: location),
                      let item = try? await request.mapItems.first else { return nil }
                let address = item.addressRepresentations
                return Place(countryCode: address?.region?.identifier, name: address?.cityName)
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// One of the bundled catalogs (animals, or plants and fungi), opened for identification.
@MainActor
final class AnimalLibrary {
    let kingdom: Kingdom
    let database: AnimalDatabase?

    init(kingdom: Kingdom, languageCode: String) throws {
        self.kingdom = kingdom
        guard let url = Bundle.main.url(forResource: kingdom.catalogResource, withExtension: "sqlite") else {
            throw SpeciesClassifier.Failure.tableMissing
        }
        let ranges = Bundle.main.url(forResource: kingdom.rangesResource, withExtension: "sqlite")
        // Only the names are needed besides the catalog itself.
        let names = Bundle.main.url(forResource: kingdom == .animals ? "AnimalNames" : "PlantNames",
                                    withExtension: "sqlite")
        database = try AnimalDatabase(url: url, rangesURL: ranges, companionURLs: names.map { [$0] } ?? [],
                                      languageCode: languageCode)
    }

    func taxa(at point: GeoPoint, among candidates: Set<Int>, tolerance: Double) async throws -> Set<Int> {
        try await database?.taxa(atLatitude: point.latitude, longitude: point.longitude,
                                 tolerance: tolerance, among: candidates) ?? []
    }

    func observations(of ids: [Int], inCountry code: String) async throws -> [Int: Int] {
        try await database?.observations(of: ids, inCountry: code) ?? [:]
    }

    func animal(id: Int) async throws -> Animal? {
        try await database?.animal(id: id)
    }
}

// Names the shared model files refer to for app features this tool doesn't have
// (scrolling to the top of a tab, saving downloads for offline use).
enum ScrollTop {
    static let id = "scrollTop"
}

/// The app's offline store, reduced to what `TaxonMediaService` and `TaxonSounds` use: the
/// species' photo lists are kept in the Caches folder, so a species is looked up only once.
enum OfflineCache {
    private static let directory: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = caches.appending(path: "BatchClassify/Media", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static func mediaFile(taxonID: Int, language: String) -> URL {
        directory.appending(path: "\(taxonID)-\(language).json")
    }

    static func media(taxonID: Int, language: String) -> TaxonMedia? {
        guard let data = try? Data(contentsOf: mediaFile(taxonID: taxonID, language: language)) else { return nil }
        return try? JSONDecoder().decode(TaxonMedia.self, from: data)
    }

    static func storeMedia(_ media: TaxonMedia, taxonID: Int, language: String) {
        guard let data = try? JSONEncoder().encode(media) else { return }
        try? data.write(to: mediaFile(taxonID: taxonID, language: language), options: .atomic)
    }

    static func soundFile(for sound: TaxonSound) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "sound-\(sound.id)")
    }
}
