import Foundation
import Observation

/// The animals of the selected countries/regions, loaded once and shared by every
/// level of the browse hierarchy. Several selected regions are merged: an animal
/// appears once, with its observation counts added up.
@MainActor
@Observable
final class RegionCatalog {
    let regions: [Region]
    private(set) var animals: [Animal] = []
    private(set) var isLoading = true
    private(set) var loadError: String?
    /// Show only animals endemic to (one of) the selected regions (applies to every level).
    var endemicOnly = false
    private(set) var endemicCount = 0

    private let regionIDs: Set<String>

    private struct CacheKey: Hashable {
        let node: BrowseNode
        let endemicOnly: Bool
    }

    @ObservationIgnored private var nodeCache: [CacheKey: [Animal]] = [:]

    init(regions: [Region]) {
        self.regions = regions
        self.regionIDs = Set(regions.map(\.id))
    }

    /// "Kenya", "Kenya & Tanzania", or "Kenya +2".
    var displayName: String {
        let names = regions.map(\.displayName)
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) & \(names[1])"
        default: return "\(names[0]) +\(names.count - 1)"
        }
    }

    func load(using library: AnimalLibrary) async {
        guard animals.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            var merged: [Int: Animal] = [:]
            for region in regions {
                for animal in try await library.animals(in: region) {
                    if var existing = merged[animal.id] {
                        existing.regionObservationCount += animal.regionObservationCount
                        merged[animal.id] = existing
                    } else {
                        merged[animal.id] = animal
                    }
                }
            }
            // Most observed in the selection first; ties by worldwide observations, then name.
            animals = merged.values.sorted {
                if $0.regionObservationCount != $1.regionObservationCount {
                    return $0.regionObservationCount > $1.regionObservationCount
                }
                if $0.observationCount != $1.observationCount {
                    return $0.observationCount > $1.observationCount
                }
                return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
            endemicCount = animals.lazy.filter { self.isEndemic($0) }.count
            nodeCache = [:]
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Animals belonging to a node (honouring the endemic filter), most observed first.
    func animals(in node: BrowseNode) -> [Animal] {
        if node == .root && !endemicOnly { return animals }
        let key = CacheKey(node: node, endemicOnly: endemicOnly)
        if let cached = nodeCache[key] { return cached }
        let result = animals.filter { node.matches($0) && (!endemicOnly || isEndemic($0)) }
        nodeCache[key] = result
        return result
    }

    /// Endemic to one of the selected regions.
    func isEndemic(_ animal: Animal) -> Bool {
        animal.endemicRegionIDs.contains { regionIDs.contains($0) }
    }
}
