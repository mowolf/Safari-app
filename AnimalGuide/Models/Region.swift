import Foundation

/// A country, or an aggregate of countries (UN subregion, continent or the whole world).
struct Region: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case country, subregion, continent, world
    }

    /// Every animal in the catalog; selected until the user picks other regions.
    static let worldID = "world"

    let id: String
    let kind: Kind
    let name: String
    let isoCode: String?
    let parentID: String?
    let taxonCount: Int

    /// Country names are localized through the system; aggregates use the
    /// Natural Earth English name.
    var displayName: String {
        if kind == .world { return String(localized: "World") }
        if kind == .country, let isoCode,
           let localized = Locale.current.localizedString(forRegionCode: isoCode) {
            return localized
        }
        // Subregion and continent names come from Natural Earth; the String
        // Catalog holds their translations.
        return String(localized: String.LocalizationValue(name))
    }

    var flag: String? {
        guard kind == .country, let isoCode else { return nil }
        return Self.flag(forISOCode: isoCode)
    }

    /// The flag emoji for a two-letter country code.
    static func flag(forISOCode isoCode: String) -> String? {
        guard isoCode.count == 2 else { return nil }
        let scalars = isoCode.uppercased().unicodeScalars.compactMap {
            UnicodeScalar(127_397 + $0.value)
        }
        guard scalars.count == 2 else { return nil }
        return String(String.UnicodeScalarView(scalars))
    }

    var symbol: String {
        switch kind {
        case .country: "flag"
        case .subregion: "map"
        case .continent: "globe.europe.africa"
        case .world: "globe"
        }
    }
}
