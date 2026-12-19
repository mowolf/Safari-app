import SwiftData
import SwiftUI

struct UnidentifiedSightingsView: View {
    @Query(filter: #Predicate<Sighting> { $0.needsIdentification },
           sort: \Sighting.createdAt, order: .reverse)
    private var sightings: [Sighting]
    @State private var editingSighting: Sighting?

    var body: some View {
        List(sightings) { sighting in
            Button { editingSighting = sighting } label: {
                SightingRow(sighting: sighting)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if sightings.isEmpty {
                ContentUnavailableView("No Unidentified Sightings", systemImage: "binoculars")
            }
        }
        .navigationTitle("Unidentified Sightings")
        .sheet(item: $editingSighting) { sighting in
            SightingEditorView(sighting: sighting)
        }
    }
}

/// Searches names in the bundled database, including animals outside the current region.
struct SightingAnimalPicker: View {
    @Environment(\.kingdom) private var kingdom
    @Binding var selection: Animal?
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var results: [Animal] = []
    @State private var isSearching = false
    @State private var searchFailed = false

    var body: some View {
        let search = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        List(results) { animal in
            Button {
                selection = animal
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(animal.displayName).foregroundStyle(.primary)
                    if animal.hasCommonName {
                        Text(animal.scientificName).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Identify Sighting")
        .searchable(text: $searchText, prompt: "Animal name")
        .overlay {
            if search.count < 2 {
                ContentUnavailableView(kingdom.key("Search for an Animal", "Search for a Plant"), systemImage: "magnifyingglass",
                                       description: Text("Enter a common or scientific name."))
            } else if isSearching {
                ProgressView()
            } else if searchFailed {
                ContentUnavailableView(kingdom.key("Could Not Load Animals", "Could Not Load Plants"), systemImage: "exclamationmark.triangle")
            } else if results.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .task(id: search) {
            results = []
            searchFailed = false
            isSearching = search.count >= 2
            guard isSearching else { return }
            do {
                try await Task.sleep(for: .milliseconds(200))
                let matches = try await library.searchAnimals(named: search)
                try Task.checkCancellation()
                results = matches
                isSearching = false
            } catch {
                guard !Task.isCancelled else { return }
                searchFailed = true
                isSearching = false
            }
        }
    }
}
