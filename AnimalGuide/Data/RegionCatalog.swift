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
    /// Traits of the animals, loaded on first use by the animal finder.
    private(set) var traits: [Int: AnimalTraits] = [:]
    private(set) var traitsLoaded = false

    /// Only animals whose range includes a point (applies to every level, like `endemicOnly`).
    struct LocationFilter: Equatable {
        let point: GeoPoint
        var name: String?
        let taxonIDs: Set<Int>

        var title: String { name ?? point.formatted }
    }

    private(set) var locationFilter: LocationFilter?
    /// True while the current position or the animals at a point are looked up.
    private(set) var isUpdatingLocation = false
    private(set) var locationError: String?
    @ObservationIgnored private var locationTask: Task<Void, Never>?

    private let regionIDs: Set<String>

    private struct CacheKey: Hashable {
        let node: BrowseNode
        let endemicOnly: Bool
    }

    @ObservationIgnored private var nodeCache: [CacheKey: [Animal]] = [:]
    @ObservationIgnored private weak var library: AnimalLibrary?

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
        self.library = library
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

    /// Animals belonging to a node (honouring the endemic and location filters), most observed first.
    func animals(in node: BrowseNode) -> [Animal] {
        let atLocation = locationFilter?.taxonIDs
        if node == .root && !endemicOnly && atLocation == nil { return animals }
        let key = CacheKey(node: node, endemicOnly: endemicOnly)
        if let cached = nodeCache[key] { return cached }
        let result = animals.filter {
            node.matches($0) && (!endemicOnly || isEndemic($0)) && (atLocation?.contains($0.id) ?? true)
        }
        nodeCache[key] = result
        return result
    }

    func loadTraits() async {
        guard !traitsLoaded, let library else { return }
        var merged: [Int: AnimalTraits] = [:]
        for region in regions {
            let regionTraits = (try? await library.traits(in: region)) ?? [:]
            merged.merge(regionTraits) { first, _ in first }
        }
        traits = merged
        traitsLoaded = true
    }

    /// Animals the finder searches: the whole selection, narrowed by the location filter.
    var finderAnimals: [Animal] {
        guard let ids = locationFilter?.taxonIDs else { return animals }
        return animals.filter { ids.contains($0.id) }
    }

    // MARK: Location filter

    /// Filters to the animals living at the device's current position.
    func filterByCurrentLocation() {
        runLocationTask {
            try await LocationLookup.currentPosition()
        }
    }

    /// Filters to the animals whose range includes `point`.
    func filter(at point: GeoPoint) {
        runLocationTask { point }
    }

    func clearLocationFilter() {
        locationTask?.cancel()
        locationTask = nil
        isUpdatingLocation = false
        locationError = nil
        locationFilter = nil
        nodeCache = [:]
    }

    private func runLocationTask(_ position: @escaping @MainActor () async throws -> GeoPoint) {
        locationTask?.cancel()
        isUpdatingLocation = true
        locationError = nil
        locationTask = Task {
            do {
                let point = try await position()
                let candidates = Set(animals.map(\.id))
                async let place = LocationLookup.place(at: point)
                let ids = try await library?.taxa(at: point, among: candidates) ?? []
                let name = await place?.name
                try Task.checkCancellation()
                locationFilter = LocationFilter(point: point, name: name, taxonIDs: ids)
                nodeCache = [:]
            } catch is CancellationError {
                return // a newer request or clearLocationFilter() took over
            } catch {
                locationError = error.localizedDescription
            }
            isUpdatingLocation = false
        }
    }

    /// Endemic to one of the selected regions.
    func isEndemic(_ animal: Animal) -> Bool {
        animal.endemicRegionIDs.contains { regionIDs.contains($0) }
    }
}
