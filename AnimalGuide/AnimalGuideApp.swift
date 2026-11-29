import SwiftUI
import SwiftData

@main
struct AnimalGuideApp: App {
    @State private var library = AnimalLibrary()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
        }
        .modelContainer(for: [SeenAnimal.self, Sighting.self])
    }
}
