import SwiftUI

extension EnvironmentValues {
    /// Switches to the Life List tab.
    @Entry var showLifeList: (@MainActor () -> Void)?
}

struct RootView: View {
    private enum TabID: Hashable { case explore, lifeList }

    @Environment(AnimalLibrary.self) private var library
    @State private var selectedTab = TabID.explore
    /// Comma-separated ids of the regions chosen in Explore.
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = ""
    /// Animals of the selected regions, shared by both tabs (animal pages in the life list
    /// link to related animals and similar ones in the selected regions too).
    @State private var catalog: RegionCatalog?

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
                    Tab("Life List", systemImage: "checklist", value: TabID.lifeList) {
                        LifeListView()
                    }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
                .environment(catalog)
                .task(id: selectedRegionIDs) { await updateCatalog() }
                .updatesWidgetSnapshot()
                .maintainsTags()
                .showsOnboardingOnFirstLaunch()
            }
        }
        .task { await library.load() }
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
