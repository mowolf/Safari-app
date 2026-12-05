import SwiftUI

extension EnvironmentValues {
    /// Switches to the Life List tab.
    @Entry var showLifeList: (@MainActor () -> Void)?
}

struct RootView: View {
    private enum TabID: Hashable { case explore, identify, lifeList }

    @Environment(AnimalLibrary.self) private var library
    @State private var selectedTab = TabID.explore
    @State private var pendingAnimalLink: AnimalLink?
    @State private var presentedAnimalLink: AnimalLink?
    @State private var isAddingSighting = false
    /// Comma-separated ids of the regions chosen in Explore.
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = ""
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
                .tabViewBottomAccessory {
                    Button {
                        isAddingSighting = true
                    } label: {
                        Label("Add Sighting", systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
                .sheet(isPresented: $isAddingSighting, onDismiss: openPendingAnimal) {
                    SightingEditorView()
                }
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
            }
        }
        .onOpenURL { url in
            if let link = AnimalLink(url: url) { pendingAnimalLink = link }
        }
        .task { await library.load() }
    }

    private func openPendingAnimal() {
        guard let pendingAnimalLink, presentedAnimalLink == nil, !isAddingSighting else { return }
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
                AnimalFinderView(isTab: true)
                    .regionDestinations()
                    .id(ObjectIdentifier(catalog)) // fresh finder per selection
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
