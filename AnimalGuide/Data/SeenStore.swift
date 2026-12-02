import SwiftUI
import SwiftData
import Observation

/// The ids of the animals on the life list, for long animal lists.
///
/// Lists read it only inside each row (`SeenReader`) and the progress card, so marking an
/// animal seen redraws those, not the whole list: redrawing a long list of cards could
/// make it jump away from the animal just marked.
@MainActor
@Observable
final class SeenStore {
    fileprivate(set) var ids: Set<Int> = []

    func contains(_ taxonID: Int) -> Bool { ids.contains(taxonID) }
}

extension View {
    /// Provides a `SeenStore` kept up to date with the life list.
    func providesSeenStore(_ store: SeenStore) -> some View {
        environment(store)
            .background { SeenStoreUpdater(store: store) }
    }
}

/// Invisible: holds the life list query, so only this view redraws when it changes.
private struct SeenStoreUpdater: View {
    let store: SeenStore
    @Query private var records: [SeenAnimal]

    var body: some View {
        Color.clear
            .onChange(of: records.map(\.taxonID), initial: true) { _, ids in
                let set = Set(ids)
                if store.ids != set { store.ids = set }
            }
    }
}

/// Reads whether an animal is seen in its own body (see `SeenStore`).
struct SeenReader<Content: View>: View {
    let taxonID: Int
    @ViewBuilder let content: (Bool) -> Content
    @Environment(SeenStore.self) private var store

    var body: some View {
        content(store.contains(taxonID))
    }
}

/// `RegionProgressView` for a list of animals, counting the seen ones itself.
struct SeenProgressView: View {
    let animals: [Animal]
    var label = String(localized: "seen here")
    @Environment(SeenStore.self) private var store

    var body: some View {
        RegionProgressView(seen: animals.lazy.filter { store.contains($0.id) }.count,
                           total: animals.count, label: label)
    }
}
