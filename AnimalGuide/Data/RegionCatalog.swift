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
    /// Plants: hide those brought to the selected regions by people (WCVP's introduced
    /// records; plants without a record stay).
    var hideIntroduced = false
    private(set) var introducedCount = 0
    /// Group and habitat chosen in the species lists; kept while the regions stay selected,
    /// so a list opened again (or returned to) shows the same animals.
    var listGroupFilter: AnimalGroup?
    var traitFilters = BrowseTraitFilters() {
        didSet { clearCaches() }
    }
    var isLoadingTraitFilters: Bool { !traitFilters.isEmpty && !traitsLoaded }
    /// What is typed into Explore's search field; applied as `searchQuery` once typing pauses.
    var searchText = ""
    /// A filter like the others: only animals whose names or taxonomy contain it (trimmed).
    private(set) var searchQuery = "" {
        didSet { clearCaches() }
    }

    func applySearchText() {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if query != searchQuery { searchQuery = query }
    }

    func clearSearch() {
        searchText = ""
        searchQuery = ""
    }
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
        var hideIntroduced = false
        let applyingTraits: Bool
        var order: AnimalOrder = .observations
    }

    /// Every list below is worked out once per node, filters and order: the world has
    /// ~170,000 animals, too many to filter, group or sort again on every redraw.
    @ObservationIgnored private var nodeCache: [CacheKey: [Animal]] = [:]
    @ObservationIgnored private var levelCache: [CacheKey: BrowseNode.Level?] = [:]
    @ObservationIgnored private var taxonCountCache: [CacheKey: [TaxonCount]] = [:]
    /// Sort positions and search keys, prepared in the background after loading (and
    /// right away if a list needs one sooner).
    @ObservationIgnored private var preparedNameRanks: [Int: Int]?
    @ObservationIgnored private var preparedScientificRanks: [Int: Int]?
    @ObservationIgnored private var preparedSearchKeys: [Int: [UInt8]]?
    @ObservationIgnored private var preparedVocabulary: Set<[UInt8]>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    /// Animals per group in the whole selection, ignoring the browse filters.
    private(set) var groupCounts: [AnimalGroup: Int] = [:]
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
                        existing.nativeStatus = NativeStatus.merged(existing.nativeStatus, animal.nativeStatus)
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
            introducedCount = animals.lazy.filter { $0.nativeStatus?.isIntroduced == true }.count
            groupCounts = animals.reduce(into: [:]) { $0[$1.group, default: 0] += 1 }
            nameVariants = await library.searchableNameVariants()
            clearCaches()
            prepareIndex()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Animals belonging to a node, with the current browse filters, most observed first.
    func animals(in node: BrowseNode, applyingTraits: Bool = true) -> [Animal] {
        let atLocation = locationFilter?.taxonIDs
        let matchTraits = applyingTraits && !traitFilters.isEmpty && traitsLoaded
        if node == .root && !endemicOnly && !hideIntroduced && atLocation == nil && !matchTraits && searchQuery.isEmpty { return animals }
        let key = cacheKey(node, applyingTraits: applyingTraits)
        if let cached = nodeCache[key] { return cached }
        let matchesSearch = searchQuery.isEmpty ? nil : searchMatcher(searchQuery)
        let result = animals.filter {
            node.matches($0) && (!endemicOnly || isEndemic($0)) && (atLocation?.contains($0.id) ?? true)
                && (!hideIntroduced || $0.nativeStatus?.isIntroduced != true)
                && (!matchTraits || traitFilters.matches(group: $0.group, traits: traits[$0.id]))
                && (matchesSearch?($0) ?? true)
        }
        storeInCache(&nodeCache, key, result)
        return result
    }

    /// `animals(in:)` in another order. Filtering keeps the order, so lists sort this once
    /// and filter it (search, hide seen …) instead of sorting what is left each time.
    func animals(in node: BrowseNode, sortedBy order: AnimalOrder) -> [Animal] {
        let unsorted = animals(in: node)
        guard order != .observations else { return unsorted }
        var key = cacheKey(node, applyingTraits: true)
        key.order = order
        if let cached = nodeCache[key] { return cached }
        let result = sorted(unsorted, by: order)
        storeInCache(&nodeCache, key, result)
        return result
    }

    /// `list` (catalog animals) in an order; most observed keeps the list's own order.
    func sorted(_ list: [Animal], by order: AnimalOrder) -> [Animal] {
        sorted(list, by: order) { $0 }
    }

    func sorted<Item>(_ list: [Item], by order: AnimalOrder, animal: (Item) -> Animal) -> [Item] {
        switch order {
        case .observations:
            return list
        case .name:
            return sorted(list, ranks: nameRanks, animal: animal)
        case .scientificName:
            return sorted(list, ranks: scientificRanks, animal: animal)
        case .taxonomy:
            let bySpecies = sorted(list, ranks: scientificRanks, animal: animal)
            return TaxonomySection.sections(bySpecies) { AnimalTaxonomy(animal($0)) }.flatMap(\.items)
        }
    }

    /// `list` sorted by common name. Comparing names with the locale's rules is slow, so the
    /// whole catalog is sorted once and lists are ordered by that position.
    func sortedByName<Item>(_ list: [Item], animal: (Item) -> Animal) -> [Item] {
        sorted(list, by: .name, animal: animal)
    }

    func sortedByName(_ list: [Animal]) -> [Animal] { sorted(list, by: .name) }

    private func sorted<Item>(_ list: [Item], ranks: [Int: Int], animal: (Item) -> Animal) -> [Item] {
        // Each rank is looked up once, not twice per comparison.
        list.indices
            .map { (rank: ranks[animal(list[$0]).id] ?? .max, index: $0) }
            .sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.index < $1.index }
            .map { list[$0.index] }
    }

    /// A test for the search field's `query` (trimmed, not empty) against the animals'
    /// names and taxonomy, ignoring case and accents. Prepared once per query.
    func searchMatcher(_ query: String) -> (Animal) -> Bool {
        let keys = searchKeys
        let vocabulary = searchVocabulary
        let words = CatalogIndex.queryWords(query)
        return { animal in
            guard let key = keys[animal.id] else { return false }
            return CatalogIndex.matches(key, words, vocabulary: vocabulary)
        }
    }

    /// The next browse level below a node (see `BrowseNode.nextLevel(for:)`), worked out once.
    func nextLevel(for node: BrowseNode, applyingTraits: Bool = true) -> BrowseNode.Level? {
        let key = cacheKey(node, applyingTraits: applyingTraits)
        if let cached = levelCache[key] { return cached }
        let level = node.nextLevel(for: animals(in: node, applyingTraits: applyingTraits))
        storeInCache(&levelCache, key, level)
        return level
    }

    /// A class, order or family inside a node with how many of its animals it has, for the search.
    struct TaxonCount: Sendable {
        let rank: TaxonRank
        let value: String
        let group: AnimalGroup
        let count: Int
        /// The most observed animal of the taxon in the selected regions.
        let representativeID: Int
        /// Scientific, local and English names, folded for the search.
        let searchKey: [UInt8]
    }

    /// Every class, order and family below a node (except the ranks the node already fixes).
    func taxonCounts(in node: BrowseNode) -> [TaxonCount] {
        let key = cacheKey(node, applyingTraits: true)
        if let cached = taxonCountCache[key] { return cached }
        let constrained = Set(node.constraints.map(\.rank))
        let ranks = TaxonRank.allCases.filter { !constrained.contains($0) }
        // The animals are most observed first, so the first one seen for a taxon is its
        // most observed member.
        var entries: [String: (rank: TaxonRank, value: String, group: AnimalGroup, count: Int, id: Int)] = [:]
        for animal in animals(in: node) {
            for rank in ranks {
                guard let value = rank.value(of: animal) else { continue }
                entries[HigherTaxon.key(rank, value), default: (rank, value, animal.group, 0, animal.id)].count += 1
            }
        }
        let result = entries.values.map { entry in
            let taxon = library?.higherTaxon(entry.rank, entry.value)
            let names = [entry.value, taxon?.localName, taxon?.englishName].compactMap { $0 }
            return TaxonCount(rank: entry.rank, value: entry.value, group: entry.group, count: entry.count,
                              representativeID: entry.id,
                              searchKey: CatalogIndex.folded(names.joined(separator: " ")))
        }
        storeInCache(&taxonCountCache, key, result)
        return result
    }

    private func cacheKey(_ node: BrowseNode, applyingTraits: Bool) -> CacheKey {
        CacheKey(node: node, endemicOnly: endemicOnly, hideIntroduced: hideIntroduced,
                 applyingTraits: applyingTraits && !traitFilters.isEmpty && traitsLoaded)
    }

    /// Keeps the caches from growing without bound while browsing many levels.
    private func storeInCache<Value>(_ cache: inout [CacheKey: Value], _ key: CacheKey, _ value: Value) {
        if cache.count >= 40 { cache.removeAll() }
        cache[key] = value
    }

    private func clearCaches() {
        nodeCache.removeAll()
        levelCache.removeAll()
        taxonCountCache.removeAll()
    }

    private var nameRanks: [Int: Int] {
        if let preparedNameRanks { return preparedNameRanks }
        let ranks = CatalogIndex.nameRanks(animals)
        preparedNameRanks = ranks
        return ranks
    }

    private var scientificRanks: [Int: Int] {
        if let preparedScientificRanks { return preparedScientificRanks }
        let ranks = CatalogIndex.scientificRanks(animals)
        preparedScientificRanks = ranks
        return ranks
    }

    private var searchKeys: [Int: [UInt8]] {
        if let preparedSearchKeys { return preparedSearchKeys }
        let keys = CatalogIndex.searchKeys(animals, nameVariants: nameVariants)
        preparedSearchKeys = keys
        return keys
    }

    private var searchVocabulary: Set<[UInt8]> {
        if let preparedVocabulary { return preparedVocabulary }
        let words = CatalogIndex.vocabulary(searchKeys.values)
        preparedVocabulary = words
        return words
    }

    /// Builds the index parts in the background, the quick ones first.
    private func prepareIndex() {
        indexTask?.cancel()
        preparedNameRanks = nil
        preparedScientificRanks = nil
        preparedSearchKeys = nil
        preparedVocabulary = nil
        let animals = animals
        let variants = nameVariants
        indexTask = Task {
            let keys = await Task.detached(priority: .utility) {
                CatalogIndex.searchKeys(animals, nameVariants: variants)
            }.value
            guard !Task.isCancelled else { return }
            if preparedSearchKeys == nil { preparedSearchKeys = keys }
            let vocabulary = await Task.detached(priority: .utility) { CatalogIndex.vocabulary(keys.values) }.value
            guard !Task.isCancelled else { return }
            if preparedVocabulary == nil { preparedVocabulary = vocabulary }
            let scientific = await Task.detached(priority: .utility) { CatalogIndex.scientificRanks(animals) }.value
            guard !Task.isCancelled else { return }
            if preparedScientificRanks == nil { preparedScientificRanks = scientific }
            let names = await Task.detached(priority: .utility) { CatalogIndex.nameRanks(animals) }.value
            guard !Task.isCancelled else { return }
            if preparedNameRanks == nil { preparedNameRanks = names }
        }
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
            clearCaches()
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
        clearCaches()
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
                clearCaches()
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

/// The orders lists can be sorted in.
enum AnimalOrder: Hashable, Sendable {
    /// Most observed in the selected regions first (the catalog's own order).
    case observations
    case name
    case scientificName
    /// Group, class, order and family, by scientific name inside each family.
    case taxonomy
}

/// Sort positions and search keys of a region's animals.
enum CatalogIndex {
    /// Each animal's position in a localized sort by common name.
    static func nameRanks(_ animals: [Animal]) -> [Int: Int] {
        let names = animals.map { (id: $0.id, name: $0.displayName) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Dictionary(names.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func scientificRanks(_ animals: [Animal]) -> [Int: Int] {
        let names = animals.map { (id: $0.id, name: Array($0.scientificName.utf8)) }
            .sorted { $0.name.lexicographicallyPrecedes($1.name) }
        return Dictionary(names.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Names and taxonomy, folded (no case or accents) as UTF-8, for a fast substring search.
    static func searchKeys(_ animals: [Animal], nameVariants: [Int: String]) -> [Int: [UInt8]] {
        Dictionary(animals.map { animal in
            let key = nameVariants[animal.id].map { animal.searchKey + " " + $0 } ?? animal.searchKey
            return (animal.id, folded(key))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Text without case, accents or width differences, as UTF-8.
    static func folded(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8)
    }

    /// The folded words of a search query.
    static func queryWords(_ query: String) -> [[UInt8]] {
        query.split(whereSeparator: { $0.isWhitespace }).map { folded(String($0)) }.filter { !$0.isEmpty }
    }

    /// Every word of the search keys: the names that compounds are made of.
    static func vocabulary<Keys: Sequence>(_ keys: Keys) -> Set<[UInt8]> where Keys.Element == [UInt8] {
        var words = Set<[UInt8]>()
        for key in keys {
            var start = 0
            for index in 0...key.count where index == key.count || !isWordByte(key[index]) {
                if index - start >= 3 { words.insert(Array(key[start..<index])) }
                start = index + 1
            }
        }
        return words
    }

    /// Whether every query word matches a word of `haystack`: at the start of a word
    /// ("Esel" finds "Eselspinguin"), or as the last part of a compound ("Esel" finds
    /// "Wildesel" and "Tibetwildesel"). A compound ends in the longest name it ends with, so
    /// "Kaukasusziesel" is a Ziesel and no Esel; without a known name, its first part needs
    /// three letters ("Ziesel" is no Esel either).
    static func matches(_ haystack: [UInt8], _ words: [[UInt8]], vocabulary: Set<[UInt8]>) -> Bool {
        words.allSatisfy { matchesWord(haystack, $0, vocabulary: vocabulary) }
    }

    /// Letters and digits; bytes of non-ASCII characters (ß, ø …) count as letters.
    private static func isWordByte(_ byte: UInt8) -> Bool {
        byte >= 0x80 || (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x41 && byte <= 0x5A)
    }

    private static func matchesWord(_ hay: [UInt8], _ needle: [UInt8], vocabulary: Set<[UInt8]>) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= hay.count else { return false }
        let last = hay.count - needle.count
        var wordStart = 0
        var start = 0
        while start <= last {
            if start > 0 && !isWordByte(hay[start - 1]) { wordStart = start }
            if hay[start] == needle[0] {
                var offset = 1
                while offset < needle.count && hay[start + offset] == needle[offset] { offset += 1 }
                if offset == needle.count {
                    if start == wordStart { return true }
                    let end = start + needle.count
                    if (end == hay.count || !isWordByte(hay[end])) && needle.count >= 3
                        && compoundEnds(in: Array(hay[wordStart..<end]), needle, vocabulary: vocabulary) {
                        return true
                    }
                }
            }
            start += 1
        }
        return false
    }

    /// Whether `word` (which ends with `needle`) is a compound whose last part is `needle`.
    private static func compoundEnds(in word: [UInt8], _ needle: [UInt8], vocabulary: Set<[UInt8]>) -> Bool {
        // The longest known name the word ends with, with at least three letters before it.
        var length = word.count - 3
        while length >= needle.count {
            let tail = Array(word[(word.count - length)...])
            if vocabulary.contains(tail) {
                return tail.starts(with: needle) || compoundEnds(in: tail, needle, vocabulary: vocabulary)
            }
            length -= 1
        }
        return word.count - needle.count >= 3
    }

    /// Whether `needle` occurs in `haystack` (both `folded`).
    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard !needle.isEmpty else { return true }
        guard needle.count <= haystack.count else { return false }
        return haystack.withUnsafeBufferPointer { hay in
            needle.withUnsafeBufferPointer { pattern in
                let first = pattern[0]
                let last = hay.count - pattern.count
                var start = 0
                while start <= last {
                    if hay[start] == first {
                        var offset = 1
                        while offset < pattern.count && hay[start + offset] == pattern[offset] { offset += 1 }
                        if offset == pattern.count { return true }
                    }
                    start += 1
                }
                return false
            }
        }
    }
}
