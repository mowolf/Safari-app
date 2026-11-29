import SwiftUI
import SwiftData

@main
struct AnimalGuideApp: App {
    @State private var library = AnimalLibrary()

    init() {
        // Taxon photos are loaded with AsyncImage, which uses the shared URL cache.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 512 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
        }
        .modelContainer(for: [SeenAnimal.self, Sighting.self])
    }
}
