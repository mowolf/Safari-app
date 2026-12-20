import SwiftUI

extension EnvironmentValues {
    /// Switches to the Life List tab.
    @Entry var showLifeList: (@MainActor () -> Void)?
}

struct RootView: View {
    private enum TabID: Hashable { case explore, identify, lifeList }

    /// The animal catalog, opened at launch.
    @Environment(AnimalLibrary.self) private var animalLibrary
    /// Plants and fungi, opened the first time the switch is set to them.
    @State private var plantLibrary = AnimalLibrary(kingdom: .plants)
    @AppStorage(Kingdom.storageKey) private var kingdom = Kingdom.animals
    #if SCREENSHOTS
    @Environment(\.modelContext) private var modelContext
    #endif
    @State private var selectedTab = TabID.explore
    @State private var pendingAnimalLink: AnimalLink?
    @State private var presentedAnimalLink: AnimalLink?
    /// Comma-separated ids of the regions chosen in Explore.
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = Region.worldID
    /// Animals (or plants) of the selected regions, shared by both tabs (animal pages in the
    /// life list link to related animals and similar ones in the selected regions too).
    /// One per kingdom, so switching back is instant.
    @State private var catalogs: [Kingdom: RegionCatalog] = [:]
    @State private var seenStore = SeenStore()

    private var library: AnimalLibrary { kingdom == .plants ? plantLibrary : animalLibrary }
    private var catalog: RegionCatalog? { catalogs[kingdom] }

    var body: some View {
        Group {
            switch library.state {
            case .loading:
                ProgressView(kingdom.key("Loading animals…", "Loading plants…"))
            case .failed(let message):
                ContentUnavailableView {
                    Label(kingdom.key("Animal Data Unavailable", "Plant Data Unavailable"),
                          systemImage: "externaldrive.badge.xmark")
                } description: {
                    Text(message)
                } actions: {
                    if kingdom == .plants {
                        Button("Show Animals") { kingdom = .animals }
                            .buttonStyle(.glassProminent)
                    }
                }
            case .ready:
                TabView(selection: $selectedTab) {
                    Tab("Explore", systemImage: "binoculars", value: TabID.explore) {
                        ExploreView()
                            .environment(\.showLifeList, { selectedTab = .lifeList })
                            .id(kingdom) // fresh navigation per catalog
                    }
                    // Identifying needs the animal features; plants get it once they have theirs.
                    Tab("Identify", systemImage: "sparkle.magnifyingglass", value: TabID.identify) {
                        IdentifyTab(chooseRegion: { selectedTab = .explore })
                    }
                    .hidden(kingdom == .plants)
                    Tab("Life List", systemImage: "checklist", value: TabID.lifeList) {
                        LifeListView()
                            .id(kingdom)
                    }
                }
                // A sidebar on iPad and Mac (switchable to tabs), the tab bar on iPhone.
                .tabViewStyle(.sidebarAdaptable)
                .tabBarMinimizeBehavior(.onScrollDown)
                .sheet(item: $presentedAnimalLink, onDismiss: openPendingAnimal) { link in
                    LinkedAnimalView(link: link)
                }
                .task(id: pendingAnimalLink) { openPendingAnimal() }
                .environment(catalog)
                .providesSeenStore(seenStore)
                .task(id: CatalogKey(regions: selectedRegionIDs, kingdom: kingdom)) { await updateCatalog() }
                .onChange(of: kingdom) { _, new in
                    if new == .plants && selectedTab == .identify { selectedTab = .explore }
                }
                .updatesWidgetSnapshot()
                .maintainsTags()
                .showsOnboardingOnFirstLaunch()
                #if SCREENSHOTS
                .task {
                    await ScreenshotMode.seed(modelContext, library: library)
                    selectedTab = switch ScreenshotMode.tab {
                    case "identify": .identify
                    case "lifeList": .lifeList
                    default: .explore
                    }
                }
                #endif
            }
        }
        .onOpenURL { url in
            if let link = AnimalLink(url: url), link != presentedAnimalLink { pendingAnimalLink = link }
        }
        .environment(library)
        .environment(\.kingdom, kingdom)
        .environment(\.catalogLibraries, [.animals: animalLibrary, .plants: plantLibrary])
        .task(id: kingdom) { await library.load() }
        .task {
            guard PhotoIdentificationSelfTest.isRequested else { return }
            await PhotoIdentificationSelfTest.run(libraries: [animalLibrary, plantLibrary])
        }
    }

    private struct CatalogKey: Equatable {
        let regions: String
        let kingdom: Kingdom
    }

    private func openPendingAnimal() {
        guard let pendingAnimalLink, presentedAnimalLink == nil else { return }
        presentedAnimalLink = pendingAnimalLink
        self.pendingAnimalLink = nil
    }

    /// A fresh catalog when the selection changes (and only then: filters and loaded
    /// traits survive switching tabs).
    private func updateCatalog() async {
        let library = library
        guard case .ready = library.state else { return }
        let kingdom = library.kingdom
        let regions = library.withoutNested(
            selectedRegionIDs.split(separator: ",").compactMap { library.regionsByID[String($0)] })
        guard regions.map(\.id) != catalogs[kingdom]?.regions.map(\.id) else { return }
        guard !regions.isEmpty else {
            catalogs[kingdom] = nil
            return
        }
        let new = RegionCatalog(regions: regions)
        catalogs[kingdom] = new
        await new.load(using: library)
    }
}

private struct LinkedAnimalView: View {
    let link: AnimalLink
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AnimalLoaderView(taxonID: link.taxonID)
                .regionDestinations()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// The animal finder as its own tab, for the regions selected in Explore.
private struct IdentifyTab: View {
    let chooseRegion: () -> Void
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?

    var body: some View {
        NavigationStack {
            if let catalog {
                #if SCREENSHOTS
                AnimalFinderView(initialCriteria: ScreenshotMode.finder == nil ? nil : ScreenshotMode.finderCriteria, isTab: true)
                    .regionDestinations()
                    .navigationDestination(isPresented: .constant(ScreenshotMode.finder == "results")) {
                        AnimalFinderResultsView(criteria: ScreenshotMode.finderCriteria)
                    }
                    .id(ObjectIdentifier(catalog))
                #else
                AnimalFinderView(isTab: true)
                    .regionDestinations()
                    .id(ObjectIdentifier(catalog)) // fresh finder per selection
                #endif
            } else {
                ContentUnavailableView {
                    Label("Where are you exploring?", systemImage: "map")
                } description: {
                    Text("Choose a country or region to see the animals that live there.")
                } actions: {
                    Button("Choose Region", action: chooseRegion)
                        .buttonStyle(.glassProminent)
                }
                .navigationTitle("Identify an Animal")
            }
        }
    }
}
