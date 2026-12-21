import Foundation

/// An animal taxon (usually a species) from the bundled iNaturalist catalog.
struct Animal: Identifiable, Hashable, Sendable {
    let id: Int
    let scientificName: String
    /// Vernacular name in the user's language, if the catalog has one.
    let localName: String?
    /// Preferred English vernacular name.
    let englishName: String?
    let rank: String?
    let group: AnimalGroup
    let phylum: String?
    let className: String?
    let order: String?
    let family: String?
    let genus: String?
    /// Number of countries whose area the taxon's range overlaps.
    let countryCount: Int
    /// Country, subregion and continent ids where the taxon is endemic
    /// (≥ 95 % of its range on land lies inside), smallest first.
    var endemicRegionIDs: [String] = []
    /// iNaturalist observations worldwide.
    var observationCount = 0
    /// iNaturalist observations inside the region the animal was loaded for.
    var regionObservationCount = 0
    /// Plants: WCVP's life form ("tree", "shrub or tree", "perennial" …), nil for animals.
    var growthForm: String? = nil
    /// Plants: native to or introduced in the region it was loaded for (WCVP); nil when unknown.
    var nativeStatus: NativeStatus? = nil
    /// A domestic animal (cat, cattle, chicken …), listed where people keep it.
    var isDomestic = false

    /// Plants that grow as trees, at least sometimes ("shrub or tree", "herbaceous tree").
    var isTree: Bool {
        growthForm?.split(separator: " ").contains("tree") ?? false
    }

    var commonName: String? { localName ?? englishName }
    var displayName: String { commonName ?? scientificName }
    var hasCommonName: Bool { commonName != nil }

    var iNaturalistURL: URL {
        URL(string: "https://www.inaturalist.org/taxa/\(id)")!
    }

    /// Text matched by the search field.
    var searchKey: String {
        [localName, englishName, scientificName, family, order]
            .compactMap { $0 }
            .joined(separator: " ")
    }
}
