import SwiftUI

/// Browse the animals of the selected region: groups → orders → families → species.
struct ExploreView: View {
    @Environment(AnimalLibrary.self) private var library
    @AppStorage("selectedRegionID") private var selectedRegionID = ""
    @State private var isPickingRegion = false

    private var region: Region? { library.regionsByID[selectedRegionID] }

    var body: some View {
        Group {
            if let region {
                RegionExploreView(region: region, changeRegion: { isPickingRegion = true })
                    .id(region.id) // fresh catalog and navigation path per region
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
                }
            }
        }
        .sheet(isPresented: $isPickingRegion) {
            RegionPickerView(selection: $selectedRegionID)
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

    init(region: Region, changeRegion: @escaping () -> Void) {
        self.changeRegion = changeRegion
        _catalog = State(initialValue: RegionCatalog(region: region))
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
