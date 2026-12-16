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
    /// Group and habitat chosen in the species lists; kept while the regions stay selected,
    /// so a list opened again (or returned to) shows the same animals.
    var listGroupFilter: AnimalGroup?
    var traitFilters = BrowseTraitFilters() {
        didSet { nodeCache.removeAll() }
    }
    var isLoadingTraitFilters: Bool { !traitFilters.isEmpty && !traitsLoaded }
    /// Traits of the animals, loaded on first use by the animal finder or the habitat chips.
    private(set) var traits: [Int: AnimalTraits] = [:]
    private(set) var traitsLoaded = false

    /// Only animals whose range includes a point (applies to every level, like `endemicOnly`).
    private(set) var locationFilter: LocationMatch?
    /// True while the current position or the animals at a point are looked up.
    private(set) var isUpdatingLocation = false
    private(set) var locationError: String?
    @ObservationIgnored private var locationTask: Task<Void, Never>?
    @ObservationIgnored private var traitsTask: Task<Void, Never>?

    private let regionIDs: Set<String>

    /// Range maps are simplified, so a point within ~10 km of a range counts as inside.
    static let locationTolerance = 0.1

    private struct CacheKey: Hashable {
        let node: BrowseNode
        let endemicOnly: Bool
        let applyingTraits: Bool
    }

    @ObservationIgnored private var nodeCache: [CacheKey: [Animal]] = [:]
    /// Each animal's position in a localized sort by name, made once on first use.
    @ObservationIgnored private var nameRanks: [Int: Int]?
    /// The text the search field matches, joined once per animal.
    @ObservationIgnored private var searchKeys: [Int: String]?
    /// Other names (e.g. "Aaskrähe" for the Rabenkrähe), added to the search keys.
    @ObservationIgnored private var nameVariants: [Int: String] = [:]
    @ObservationIgnored private var library: AnimalLibrary?

    init(regions: [Region]) {
        self.regions = regions
        self.regionIDs = Set(regions.map(\.id))
    }

    var displayName: String { Self.displayName(for: regions) }

    /// "Kenya", "Kenya & Tanzania", or "Kenya +2".
    static func displayName(for regions: [Region]) -> String {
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
            nameVariants = await library.searchableNameVariants()
            nodeCache = [:]
            nameRanks = nil
            searchKeys = nil
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Animals belonging to a node, with the current browse filters, most observed first.
    func animals(in node: BrowseNode, applyingTraits: Bool = true) -> [Animal] {
        let atLocation = locationFilter?.taxonIDs
        let matchTraits = applyingTraits && !traitFilters.isEmpty && traitsLoaded
        if node == .root && !endemicOnly && atLocation == nil && !matchTraits { return animals }
        let key = CacheKey(node: node, endemicOnly: endemicOnly, applyingTraits: matchTraits)
        if let cached = nodeCache[key] { return cached }
        let result = animals.filter {
            node.matches($0) && (!endemicOnly || isEndemic($0)) && (atLocation?.contains($0.id) ?? true)
                && (!matchTraits || traitFilters.matches(group: $0.group, traits: traits[$0.id]))
        }
        nodeCache[key] = result
        return result
    }

    /// `list` sorted by common name. Comparing names with the locale's rules is slow, so the
    /// whole catalog is sorted once and lists are ordered by that position.
    func sortedByName<Item>(_ list: [Item], animal: (Item) -> Animal) -> [Item] {
        let ranks = nameRanks ?? {
            let sorted = animals.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            let ranks = Dictionary(sorted.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            nameRanks = ranks
            return ranks
        }()
        return list.sorted { (ranks[animal($0).id] ?? .max) < (ranks[animal($1).id] ?? .max) }
    }

    func sortedByName(_ list: [Animal]) -> [Animal] { sortedByName(list) { $0 } }

    /// Whether the search field's `query` (trimmed, not empty) matches the animal's names or taxonomy.
    func matchesSearch(_ animal: Animal, query: String) -> Bool {
        let keys = searchKeys ?? {
            let keys = Dictionary(animals.map { animal in
                (animal.id, nameVariants[animal.id].map { animal.searchKey + " " + $0 } ?? animal.searchKey)
            }, uniquingKeysWith: { first, _ in first })
            searchKeys = keys
            return keys
        }()
        return (keys[animal.id] ?? animal.searchKey).localizedStandardContains(query)
    }

    func loadTraits() async {
        guard !traitsLoaded, let library else { return }
        // The list, its filter sheet and the finder can all ask at once: load only once.
        if let traitsTask { return await traitsTask.value }
        let regions = regions
        let task = Task {
            var merged: [Int: AnimalTraits] = [:]
            for region in regions {
                let regionTraits = (try? await library.traits(in: region)) ?? [:]
                merged.merge(regionTraits) { first, _ in first }
            }
            traits = merged
            nodeCache.removeAll()
            traitsLoaded = true
        }
        traitsTask = task
        await task.value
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
                guard let library else { throw LocationLookup.Failure.unavailable }
                let match = try await library.locationMatch(at: point, among: Set(animals.map(\.id)),
                                                            tolerance: Self.locationTolerance)
                try Task.checkCancellation()
                locationFilter = match
                nodeCache = [:]
            } catch is CancellationError {
                return // a newer request or clearLocationFilter() took over
            } catch {
                locationError = error.localizedDescription
            }
            isUpdatingLocation = false
        }
    }

    /// Whether `LocationFilterBanner` has something to show.
    var showsLocationStatus: Bool { locationFilter != nil || isUpdatingLocation || locationError != nil }

    /// Endemic to one of the selected regions.
    func isEndemic(_ animal: Animal) -> Bool {
        animal.endemicRegionIDs.contains { regionIDs.contains($0) }
    }
}
