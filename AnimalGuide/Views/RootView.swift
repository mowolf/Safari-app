import SwiftUI

extension EnvironmentValues {
    /// Switches to the Life List tab.
    @Entry var showLifeList: (@MainActor () -> Void)?
}

struct RootView: View {
    private enum TabID: Hashable { case explore, lifeList }

    @Environment(AnimalLibrary.self) private var library
    @State private var selectedTab = TabID.explore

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
                .updatesWidgetSnapshot()
                .maintainsTags()
                .showsOnboardingOnFirstLaunch()
            }
        }
        .task { await library.load() }
    }
}
