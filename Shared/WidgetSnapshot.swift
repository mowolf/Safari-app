import Foundation

/// What the home screen widget shows: progress in the selected region and the latest
/// animals on the life list. The app writes it into the shared App Group container
/// whenever the list or the region changes; the widget only reads it.
struct WidgetSnapshot: Codable, Sendable {
    struct RecentAnimal: Codable, Sendable, Hashable {
        let taxonID: Int
        let name: String
        /// SF Symbol of the animal's group, shown while no photo is saved.
        let symbol: String
    }

    /// "Kenya", "Kenya & Tanzania"; nil before a region is chosen.
    var regionName: String?
    var seenInRegion = 0
    var totalInRegion = 0
    var lifeListCount = 0
    /// Most recently added first.
    var recent: [RecentAnimal] = []
    var updatedAt = Date.now

    static let placeholder = WidgetSnapshot(
        regionName: "Kenya", seenInRegion: 128, totalInRegion: 1450, lifeListCount: 214, recent: [])

    var regionFraction: Double {
        totalInRegion > 0 ? Double(seenInRegion) / Double(totalInRegion) : 0
    }
}

/// Files shared by the app and the widget in the App Group container.
enum WidgetStore {
    static let appGroupID = "group.com.mowolf.AnimalGuide"
    static let widgetKind = "LifeListProgress"

    /// nil when the App Group entitlement is missing (e.g. unsigned simulator builds).
    static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appending(path: "Widget", directoryHint: .isDirectory)
    }

    private static var snapshotURL: URL? { directory?.appending(path: "snapshot.json") }

    static func photoURL(taxonID: Int) -> URL? {
        directory?.appending(path: "photo-\(taxonID).jpg")
    }

    static func load() -> WidgetSnapshot? {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let directory, let url = snapshotURL,
              let data = try? JSONEncoder().encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
