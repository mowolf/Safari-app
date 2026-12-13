#if SCREENSHOTS
import Foundation
import SwiftData

/// App Store screenshots (`appstore/screenshots/take.sh`): a sample life list from a Kenya safari,
/// kept in memory without iCloud, and the start screen from launch arguments.
/// Compiled only with the SCREENSHOTS condition, never into TestFlight or App Store builds.
enum ScreenshotMode {
    /// "explore", "identify" or "lifeList".
    static var tab: String? { UserDefaults.standard.string(forKey: "screenshotTab") }
    /// Taxon id of an animal page to open (`-screenshotAnimal 43694`).
    static var animal: Int? { UserDefaults.standard.string(forKey: "screenshotAnimal").flatMap { Int($0) } }
    /// Where an animal page starts scrolled to, from 0 (top) to 1 (bottom) (`-screenshotScroll 0.5`).
    static var scrollAnchor: Double? { UserDefaults.standard.string(forKey: "screenshotScroll").flatMap { Double($0) } }
    /// Opens the filter sheet of Explore or the life list (`-screenshotFilters YES`).
    static var showsFilters: Bool { UserDefaults.standard.bool(forKey: "screenshotFilters") }
    /// Fills in the animal finder (`-screenshotFinder features`) and shows its results (`results`).
    static var finder: String? { UserDefaults.standard.string(forKey: "screenshotFinder") }

    /// A spotted mammal, for the finder.
    static let finderCriteria = FinderCriteria(group: .mammals, colors: [.brown], patterns: [.spots])
    /// Large animals of the grasslands, for the Explore filters.
    static let exploreFilters = BrowseTraitFilters(size: .large, landscapes: [.grassland])

    static func makeContainer(schema: Schema) -> ModelContainer {
        try! ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// Fills the empty life list once the catalog is loaded (for names in the device language).
    @MainActor
    static func seed(_ context: ModelContext, library: AnimalLibrary) async {
        guard (try? context.fetchCount(FetchDescriptor<SeenAnimal>())) == 0 else { return }
        let calendar = Calendar(identifier: .gregorian)
        for (index, entry) in sightings.enumerated() {
            guard let animal = try? await library.animal(id: entry.id) else { continue }
            let date = calendar.date(from: DateComponents(year: 2026, month: 8, day: entry.day, hour: 7 + index % 9))!
            let record = SeenAnimal(animal: animal, seenAt: date)
            context.insert(record)
            let sighting = Sighting(date: date, countryCode: "KE", location: entry.place)
            context.insert(sighting)
            sighting.animal = record
        }
        try? context.save()
    }

    private static let sightings: [(id: Int, place: String, day: Int)] = [
        (43694, "Amboseli", 3),
        (43335, "Masai Mara", 6),
        (41964, "Masai Mara", 6),
        (1510574, "Masai Mara", 7),
        (42278, "Lake Nakuru", 10),
        (42405, "Lake Nakuru", 10),
        (42149, "Masai Mara", 7),
        (14939, "Amboseli", 3),
        (68137, "Amboseli", 4),
        (41886, "Masai Mara", 8),
        (42328, "Lake Nakuru", 10),
        (74832, "Lake Nakuru", 11),
        (42280, "Masai Mara", 6),
        (42122, "Masai Mara", 7),
        (201031, "Amboseli", 4),
        (74724, "Amboseli", 3),
        (20526, "Masai Mara", 8),
        (41955, "Masai Mara", 8),
        (1505670, "Lake Naivasha", 12),
        (74321, "Masai Mara", 6),
        (53, "Lake Naivasha", 12),
        (43348, "Lake Nakuru", 11),
        (2269, "Masai Mara", 9),
        (341972, "Masai Mara", 9),
        (117214, "Masai Mara", 9),
    ]
}
#endif
