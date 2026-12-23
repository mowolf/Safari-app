import SwiftUI
import Testing
import UIKit
@testable import AnimalGuide

/// Switching between animals and plants while a list is open in another tab: the list is still
/// there for a moment, when its regional catalog is already gone.
@MainActor
@Suite("Switching between animals and plants")
struct KingdomSwitchTests {
    @Observable
    final class App {
        var kingdom = Kingdom.animals
        var catalog: RegionCatalog?
        @ObservationIgnored var pageUpdates = 0
    }

    /// Like the species lists, it can't do without a catalog.
    private struct Page: View {
        let app: App
        @Environment(RegionCatalog.self) private var catalog

        var body: some View {
            let _ = app.pageUpdates += 1
            Text(catalog.displayName)
        }
    }

    private struct Root: View {
        let app: App

        var body: some View {
            Page(app: app)
                .inKingdom(.animals, requiresCatalog: true)
                .environment(\.kingdom, app.kingdom)
                .environment(AnimalLibrary())
                .environment(app.catalog)
        }
    }

    @Test("An open list survives losing its catalog and comes back with it")
    func openListSurvivesSwitch() async throws {
        let kenya = Region(id: "country:KE", kind: .country, name: "Kenya", isoCode: "KE", parentID: nil, taxonCount: 0)
        let app = App()
        app.catalog = RegionCatalog(regions: [kenya])
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Root(app: app))
        window.isHidden = false
        defer { window.isHidden = true }

        try await Task.sleep(for: .milliseconds(300))
        let first = app.pageUpdates
        #expect(first > 0)

        // Without the guard this stops the app with "No Observable object of type RegionCatalog".
        app.kingdom = .plants
        app.catalog = nil
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.pageUpdates == first)

        app.kingdom = .animals
        app.catalog = RegionCatalog(regions: [kenya])
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.pageUpdates > first)
    }
}
