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
    /// Show only animals endemic to the region (applies to every level).
    var endemicOnly = false
    private(set) var endemicCount = 0

    private struct CacheKey: Hashable {
        let node: BrowseNode
        let endemicOnly: Bool
    }

    @ObservationIgnored private var nodeCache: [CacheKey: [Animal]] = [:]

    init(region: Region) {
        self.region = region
    }

    func load(using library: AnimalLibrary) async {
        guard animals.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            animals = try await library.animals(in: region)
            endemicCount = animals.lazy.filter { $0.isEndemic(to: self.region.id) }.count
            nodeCache = [:]
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Animals belonging to a node (honouring the endemic filter), sorted by display name.
    func animals(in node: BrowseNode) -> [Animal] {
        if node == .root && !endemicOnly { return animals }
        let key = CacheKey(node: node, endemicOnly: endemicOnly)
        if let cached = nodeCache[key] { return cached }
        let regionID = region.id
        let result = animals.filter { node.matches($0) && (!endemicOnly || $0.isEndemic(to: regionID)) }
        nodeCache[key] = result
        return result
    }

    func isEndemic(_ animal: Animal) -> Bool {
        animal.isEndemic(to: region.id)
    }
}
