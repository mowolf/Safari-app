import SwiftUI

/// Browse the animals of the selected region: groups → orders → families → species.
struct ExploreView: View {
    @Environment(AnimalLibrary.self) private var library
    /// Comma-separated region ids (several countries/regions can be selected).
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = ""
    /// Single selection stored by earlier versions.
    @AppStorage("selectedRegionID") private var legacyRegionID = ""
    @State private var isPickingRegion = false

    private var selection: Binding<[String]> {
        Binding(
            get: { selectedRegionIDs.split(separator: ",").map(String.init) },
            set: { selectedRegionIDs = $0.joined(separator: ",") }
        )
    }

    private var regions: [Region] {
        library.withoutNested(selection.wrappedValue.compactMap { library.regionsByID[$0] })
    }

    var body: some View {
        Group {
            if !regions.isEmpty {
                RegionExploreView(regions: regions, changeRegion: { isPickingRegion = true })
                    .id(selectedRegionIDs) // fresh catalog and navigation path per selection
            } else {
                NavigationStack {
                    ContentUnavailableView {
                        Label("Where are you exploring?", systemImage: "map")
                    } description: {
                        Text("Choose a country or region to see the animals that live there.")
                    } actions: {
                        Button("Choose Region") { isPickingRegion = true }
                            .buttonStyle(.glassProminent)
                    }
                    .navigationTitle("Animal Guide")
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            SettingsButton()
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isPickingRegion) {
            RegionPickerView(selection: selection)
        }
        .onAppear {
            if selectedRegionIDs.isEmpty && !legacyRegionID.isEmpty {
                selectedRegionIDs = legacyRegionID
                legacyRegionID = ""
            }
        }
    }
}

/// Navigation destination listing every species below a node.
struct SpeciesList: Hashable {
    let node: BrowseNode
}

private struct RegionExploreView: View {
    let changeRegion: () -> Void
    @Environment(AnimalLibrary.self) private var library
    @State private var catalog: RegionCatalog

    init(regions: [Region], changeRegion: @escaping () -> Void) {
        self.changeRegion = changeRegion
        _catalog = State(initialValue: RegionCatalog(regions: regions))
    }

    var body: some View {
        NavigationStack {
            BrowseView(node: .root, changeRegion: changeRegion)
                .navigationDestination(for: BrowseNode.self) { node in
                    BrowseDestination(node: node)
                }
                .navigationDestination(for: SpeciesList.self) { list in
                    AnimalListView(node: list.node)
                }
                .navigationDestination(for: Animal.self) { animal in
                    AnimalDetailView(animal: animal)
                }
                .navigationDestination(for: FinderDestination.self) { _ in
                    AnimalFinderView()
                }
                .navigationDestination(for: FinderResultsDestination.self) { destination in
                    AnimalFinderResultsView(criteria: destination.criteria)
                }
        }
        .environment(catalog)
        .task { await catalog.load(using: library) }
    }
}

/// Shows the next level below a node, or its species once there is nothing left to split.
private struct BrowseDestination: View {
    let node: BrowseNode
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        if node.nextLevel(for: catalog.animals(in: node)) == nil {
            AnimalListView(node: node)
        } else {
            BrowseView(node: node)
        }
    }
}
