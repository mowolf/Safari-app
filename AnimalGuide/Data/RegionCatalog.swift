import Foundation
import Observation

/// The animals of the selected region, loaded once and shared by every level
/// of the browse hierarchy.
@MainActor
@Observable
final class RegionCatalog {
    let region: Region
    private(set) var animals: [Animal] = []
    private(set) var isLoading = true
    private(set) var loadError: String?

    @ObservationIgnored private var nodeCache: [BrowseNode: [Animal]] = [:]

    init(region: Region) {
        self.region = region
    }

    func load(using library: AnimalLibrary) async {
        guard animals.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            animals = try await library.animals(in: region)
            nodeCache = [:]
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Animals belonging to a node, sorted by display name.
    func animals(in node: BrowseNode) -> [Animal] {
        if node == .root { return animals }
        if let cached = nodeCache[node] { return cached }
        let result = animals.filter(node.matches)
        nodeCache[node] = result
        return result
    }
}
