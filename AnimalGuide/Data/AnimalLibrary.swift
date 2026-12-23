import Foundation
import Observation

/// App-wide access to the animal catalog and its regions.
@MainActor
@Observable
final class AnimalLibrary {
    enum State {
        case loading
        case ready
        case failed(String)
    }

    /// Which catalog this library opens (animals, or plants and fungi).
    let kingdom: Kingdom
    private(set) var state: State = .loading
    private(set) var database: AnimalDatabase?
    private(set) var regions: [Region] = []
    private(set) var regionsByID: [String: Region] = [:]
    private(set) var info: [String: String] = [:]
    /// Classes, orders and families keyed by `HigherTaxon.key(rank, name)`.
    private(set) var higherTaxa: [String: HigherTaxon] = [:]
    /// The first playable recording of each animal that has one, for the speaker buttons
    /// on list photos. Loaded in the background once the catalog is open.
    private(set) var listSounds: [Int: TaxonSound] = [:]

    init(kingdom: Kingdom = .animals) {
        self.kingdom = kingdom
    }

    private var isLoading = false

    func load() async {
        guard database == nil, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        guard let url = Bundle.main.url(forResource: kingdom.catalogResource, withExtension: "sqlite") else {
            if kingdom == .plants {
                state = .failed(String(localized: "The plant catalog is not part of this version of the app yet."))
                return
            }
            state = .failed(String(localized: "AnimalGuide.sqlite is not part of the app bundle. Run DataPipeline/build_database.py to create it."))
            return
        }
        do {
            let language = ContentLanguage.preferred
            let rangesURL = Bundle.main.url(forResource: kingdom.rangesResource, withExtension: "sqlite")
            let notesURL = kingdom.notesResource.flatMap { Bundle.main.url(forResource: $0, withExtension: "sqlite") }
            let companionURLs = kingdom.companionResources.compactMap {
                Bundle.main.url(forResource: $0, withExtension: "sqlite")
            }
            let database = try AnimalDatabase(url: url, rangesURL: rangesURL, notesURL: notesURL,
                                              companionURLs: companionURLs, languageCode: language)
            let regions = try await database.regions()
            let info = try await database.info()
            let higher = try await database.higherTaxa()
            self.database = database
            await WikipediaService.shared.addDatabase(database)
            self.regions = regions
            self.regionsByID = Dictionary(regions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.info = info
            self.higherTaxa = Dictionary(higher.map { (HigherTaxon.key($0.rank, $0.scientificName), $0) },
                                         uniquingKeysWith: { first, _ in first })
            state = .ready
            Task {
                listSounds = (try? await database.firstPlayableSounds()) ?? [:]
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func animals(in region: Region) async throws -> [Animal] {
        guard let database else { return [] }
        return try await database.animals(in: region.id)
    }

    func animal(id: Int) async throws -> Animal? {
        try await database?.animal(id: id)
    }

    func taxonomy(for ids: [Int]) async throws -> [Int: AnimalTaxonomy] {
        try await database?.taxonomy(for: ids) ?? [:]
    }

    func searchAnimals(named name: String) async throws -> [Animal] {
        try await database?.searchAnimals(named: name) ?? []
    }

    func traits(in region: Region) async throws -> [Int: AnimalTraits] {
        try await database?.traits(in: region.id) ?? [:]
    }

    func traits(for ids: [Int]) async throws -> [Int: AnimalTraits] {
        try await database?.traits(for: ids) ?? [:]
    }

    func traits(for animal: Animal) async throws -> AnimalTraits? {
        try await database?.traits(for: animal.id)
    }

    func plantTraits(for animal: Animal) async throws -> PlantTraits? {
        try await database?.plantTraits(for: animal.id)
    }

    func interactions(for animal: Animal) async throws -> [TaxonInteraction] {
        try await database?.interactions(for: animal.id) ?? []
    }

    func season(for animal: Animal) async throws -> AnimalSeason? {
        try await database?.season(for: animal.id)
    }

    func nativeStatuses(for animal: Animal) async throws -> [String: NativeStatus] {
        try await database?.nativeStatuses(for: animal.id) ?? [:]
    }

    /// The animal's common names in every language the catalog has, by language code.
    func names(for animal: Animal) async throws -> [String: String] {
        try await database?.names(for: animal.id) ?? [:]
    }

    /// Other names of every taxon (app language and English), for matching searches.
    func searchableNameVariants() async -> [Int: String] {
        (try? await database?.searchableNameVariants()) ?? [:]
    }

    /// The animal's other names besides the preferred one, by language code.
    func nameVariants(for animal: Animal) async throws -> [String: [String]] {
        try await database?.nameVariants(for: animal.id) ?? [:]
    }

    func countries(for animal: Animal) async throws -> [Region] {
        guard let database else { return [] }
        return try await database.countries(for: animal.id)
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Drops regions that lie inside another selected region (Kenya inside
    /// Eastern Africa), so their animals and observations are not counted twice.
    func withoutNested(_ regions: [Region]) -> [Region] {
        let ids = Set(regions.map(\.id))
        return regions.filter { region in
            var parent = region.parentID
            while let id = parent {
                if ids.contains(id) { return false }
                parent = regionsByID[id]?.parentID
            }
            return true
        }
    }

    func higherTaxon(_ rank: TaxonRank, _ name: String?) -> HigherTaxon? {
        name.flatMap { higherTaxa[HigherTaxon.key(rank, $0)] }
    }

    /// Title for a browse node: the deepest constraint's common name, else the group.
    func title(for node: BrowseNode) -> String {
        if let last = node.constraints.last {
            guard let value = last.value else { return String(localized: "Unclassified") }
            return higherTaxon(last.rank, value)?.displayName ?? value
        }
        if node.growthForm == .trees { return String(localized: "Trees") }
        return node.group?.title ?? kingdom.string("All Animals", "All Plants & Fungi")
    }

    /// The place name at a point and the animals (among `candidates`) whose range includes it.
    func locationMatch(at point: GeoPoint, among candidates: Set<Int>, tolerance: Double) async throws -> LocationMatch {
        async let place = LocationLookup.place(at: point)
        let ids = try await taxa(at: point, among: candidates, tolerance: tolerance)
        let mapped = try await database?.taxaWithRangeMaps().intersection(candidates) ?? []
        return LocationMatch(point: point, name: await place?.name, taxonIDs: ids, mappedTaxonIDs: mapped)
    }

    /// Range matching without a network request for a place name.
    func taxa(at point: GeoPoint, among candidates: Set<Int>, tolerance: Double) async throws -> Set<Int> {
        try await database?.taxa(atLatitude: point.latitude, longitude: point.longitude,
                                 tolerance: tolerance, among: candidates) ?? []
    }

    /// Bundled iNaturalist recordings; nil when the animal has none.
    func sounds(for animal: Animal) async throws -> TaxonSounds? {
        try await database?.sounds(for: [animal.id])[animal.id]
    }

    func sounds(for ids: [Int]) async throws -> [Int: TaxonSounds] {
        try await database?.sounds(for: ids) ?? [:]
    }

    func observations(of ids: [Int], inCountry code: String) async throws -> [Int: Int] {
        try await database?.observations(of: ids, inCountry: code) ?? [:]
    }

    func rangeCountries(for ids: [Int]) async throws -> [Int: Set<String>] {
        try await database?.rangeCountries(for: ids) ?? [:]
    }

    func range(for animal: Animal) async throws -> RangeMap? {
        try await database?.range(for: animal.id)
    }

    // MARK: Region hierarchy for the picker

    static let continentOrder = [
        "Africa", "Asia", "Europe", "North America", "South America",
        "Oceania", "Seven seas (open ocean)", "Antarctica",
    ]

    var continents: [Region] {
        regions
            .filter { $0.kind == .continent }
            .sorted { Self.rank($0.name) < Self.rank($1.name) }
    }

    func subregions(of continent: Region) -> [Region] {
        regions
            .filter { $0.kind == .subregion && $0.parentID == continent.id }
            .sorted { $0.name < $1.name }
    }

    func countries(in subregion: Region) -> [Region] {
        regions
            .filter { $0.kind == .country && $0.parentID == subregion.id }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private static func rank(_ continent: String) -> Int {
        continentOrder.firstIndex(of: continent) ?? continentOrder.count
    }
}
