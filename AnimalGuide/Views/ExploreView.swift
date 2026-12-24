import SwiftUI

/// Browse the animals of the selected region: groups → orders → families → species.
struct ExploreView: View {
    /// The selected regions' animals, owned by `RootView` and shared with the Life List tab.
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    /// Comma-separated region ids (several countries/regions can be selected).
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = Region.worldID
    /// Single selection stored by earlier versions.
    @AppStorage("selectedRegionID") private var legacyRegionID = ""
    @State private var isPickingRegion = false

    private var selection: Binding<[String]> {
        Binding(
            get: { selectedRegionIDs.split(separator: ",").map(String.init) },
            set: { selectedRegionIDs = $0.joined(separator: ",") }
        )
    }

    var body: some View {
        Group {
            if let catalog {
                RegionExploreView(changeRegion: { isPickingRegion = true })
                    .id(ObjectIdentifier(catalog)) // fresh navigation path per selection
                    // Not the surrounding one, which is gone before this view when switching
                    // between animals and plants.
                    .environment(catalog)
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
                    .navigationTitle("Wildtome")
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
            if !legacyRegionID.isEmpty {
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
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            BrowseView(node: .root, changeRegion: changeRegion)
                .regionDestinations()
                .scrollsToTopOnReselect(path: $path)
        }
        .providesCardGrid(path: $path)
    }
}

extension View {
    /// Tapping the shown tab again goes back to its start screen, or from there to the top.
    func scrollsToTopOnReselect(path: Binding<NavigationPath>) -> some View {
        modifier(ScrollsToTopOnReselect(path: path))
    }
}

/// Marks the top of a tab's start screen (its first row) for `scrollsToTopOnReselect`.
enum ScrollTop {
    static let id = "scrollTop"
}

private struct ScrollsToTopOnReselect: ViewModifier {
    @Binding var path: NavigationPath
    @Environment(\.tabReselections) private var reselections

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onChange(of: reselections) {
                if path.isEmpty {
                    withAnimation { proxy.scrollTo(ScrollTop.id, anchor: .top) }
                } else {
                    path = NavigationPath()
                }
            }
        }
    }
}

extension View {
    /// Navigation destinations for browsing the selected regions: hierarchy levels, species
    /// lists, animal pages and the animal finder. Used by Explore and the Life List, whose
    /// animal pages link to related animals.
    func regionDestinations() -> some View {
        navigationDestination(for: BrowseNode.self) { node in
            BrowseDestination(node: node)
                .inKingdom(node.group?.kingdom, requiresCatalog: true)
        }
        .navigationDestination(for: SpeciesList.self) { list in
            AnimalListView(node: list.node)
                .inKingdom(list.node.group?.kingdom, requiresCatalog: true)
        }
        .navigationDestination(for: Animal.self) { animal in
            AnimalDetailView(animal: animal)
                .inKingdom(animal.group.kingdom)
        }
        .navigationDestination(for: AnimalPage.self) { page in
            AnimalPagerView(page: page)
                .inKingdom(page.sequence.kingdom)
        }
        .navigationDestination(for: FinderDestination.self) { destination in
            AnimalFinderView(initialCriteria: destination.initialCriteria, similarTo: destination.similarTo)
                .inKingdom(destination.initialCriteria?.group?.kingdom, requiresCatalog: true)
        }
        .navigationDestination(for: FinderResultsDestination.self) { destination in
            AnimalFinderResultsView(criteria: destination.criteria)
                .inKingdom(destination.criteria.group?.kingdom, requiresCatalog: true)
        }
    }
}

/// Shows the next level below a node, or its species once there is nothing left to split.
private struct BrowseDestination: View {
    let node: BrowseNode
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        if catalog.nextLevel(for: node, applyingTraits: false) == nil {
            AnimalListView(node: node)
        } else {
            BrowseView(node: node)
        }
    }
}
