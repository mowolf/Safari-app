import SwiftUI

struct RootView: View {
    @Environment(AnimalLibrary.self) private var library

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
                TabView {
                    Tab("Explore", systemImage: "binoculars") {
                        ExploreView()
                    }
                    Tab("Life List", systemImage: "checklist") {
                        LifeListView()
                    }
                }
                .tabBarMinimizeBehavior(.onScrollDown)
            }
        }
        .task { await library.load() }
    }
}
