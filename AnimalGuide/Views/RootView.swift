import SwiftUI

extension EnvironmentValues {
    /// Switches to the Life List tab.
    @Entry var showLifeList: (@MainActor () -> Void)?
}

struct RootView: View {
    private enum TabID: Hashable { case explore, identify, lifeList }

    @Environment(AnimalLibrary.self) private var library
    #if SCREENSHOTS
    @Environment(\.modelContext) private var modelContext
    #endif
    @State private var selectedTab = TabID.explore
    @State private var pendingAnimalLink: AnimalLink?
    @State private var presentedAnimalLink: AnimalLink?
    /// Comma-separated ids of the regions chosen in Explore.
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = Region.worldID
    /// Animals of the selected regions, shared by both tabs (animal pages in the life list
    /// link to related animals and similar ones in the selected regions too).
    @State private var catalog: RegionCatalog?
    @State private var seenStore = SeenStore()

    var body: some View {
        Group {
            switch library.state {
            case .loading:
                ProgressView("Loading animals…")
            case .failed(let message):
                ContentUnavailableView(
                    "Animal Data Unavailable",
                    systemImage: "externaldrive.badge.xmark",
                    description: Text(message)
                )
            case .ready:
                TabView(selection: $selectedTab) {
                    Tab("Explore", systemImage: "binoculars", value: TabID.explore) {
                        ExploreView()
                            .environment(\.showLifeList, { selectedTab = .lifeList })
                    }
                    Tab("Identify", systemImage: "sparkle.magnifyingglass", value: TabID.identify) {
                        IdentifyTab(chooseRegion: { selectedTab = .explore })
                    }
                    Tab("Life List", systemImage: "checklist", value: TabID.lifeList) {
                        LifeListView()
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
                .task(id: selectedRegionIDs) { await updateCatalog() }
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
                    if let id = ScreenshotMode.animal { pendingAnimalLink = AnimalLink(url: URL(string: "animalguide://animal/\(id)")!) }
                }
                #endif
            }
        }
        .onOpenURL { url in
            if let link = AnimalLink(url: url), link != presentedAnimalLink { pendingAnimalLink = link }
        }
        .task { await library.load() }
    }

    private func openPendingAnimal() {
        guard let pendingAnimalLink, presentedAnimalLink == nil else { return }
        presentedAnimalLink = pendingAnimalLink
        self.pendingAnimalLink = nil
    }

    /// A fresh catalog when the selection changes (and only then: filters and loaded
    /// traits survive switching tabs).
    private func updateCatalog() async {
        let regions = library.withoutNested(
            selectedRegionIDs.split(separator: ",").compactMap { library.regionsByID[String($0)] })
        guard regions.map(\.id) != catalog?.regions.map(\.id) else { return }
        guard !regions.isEmpty else {
            catalog = nil
            return
        }
        let new = RegionCatalog(regions: regions)
        catalog = new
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
