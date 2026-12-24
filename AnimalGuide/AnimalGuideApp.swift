import SwiftUI
import SwiftData

@main
struct AnimalGuideApp: App {
    @State private var library = AnimalLibrary()
    @State private var offlineDownloader = OfflineDownloader()
    /// Created before the container, so it sees the first sync events.
    @State private var syncMonitor = SyncMonitor()
    private let container = Self.makeContainer()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(offlineDownloader)
                .environment(syncMonitor)
        }
        .modelContainer(container)
        .commands { AppCommands() }
    }

    /// The life list, synced through the iCloud container in the entitlements.
    ///
    /// `groupContainer: .none` keeps the store at its original place in Application
    /// Support: with the App Group entitlement, the default would move it into the
    /// group container and the existing life list would no longer be found.
    private static func makeContainer() -> ModelContainer {
        let schema = Schema([SeenAnimal.self, Sighting.self, SightingPhoto.self, AnimalTag.self, TagMembership.self])
        #if SCREENSHOTS
        return ScreenshotMode.makeContainer(schema: schema)
        #endif
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(
                schema: schema, groupContainer: .none, cloudKitDatabase: .automatic))
        } catch {
            // CloudKit could not be set up (e.g. missing container): keep working locally.
            SyncMonitor.cloudKitDisabled = true
            do {
                return try ModelContainer(for: schema, configurations: ModelConfiguration(
                    schema: schema, groupContainer: .none, cloudKitDatabase: .none))
            } catch {
                fatalError("Could not open the life list: \(error)")
            }
        }
    }
}
