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

    var commonName: String? { localName ?? englishName }
    var displayName: String { commonName ?? scientificName }
    var hasCommonName: Bool { commonName != nil }

    /// "Wolf (Canis lupus)", or the scientific name alone, for copying.
    var nameWithScientificName: String {
        guard let commonName else { return scientificName }
        return "\(commonName) (\(scientificName))"
    }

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
