import Foundation

/// The taxonomic levels used to browse below an animal group.
enum TaxonRank: String, CaseIterable, Hashable, Sendable {
    case className = "class"
    case order
    case family

    func value(of animal: Animal) -> String? {
        switch self {
        case .className: animal.className
        case .order: animal.order
        case .family: animal.family
        }
    }

    var pluralTitle: String {
        switch self {
        case .className: String(localized: "Classes")
        case .order: String(localized: "Orders")
        case .family: String(localized: "Families")
        }
    }
}

/// A class, order or family from the iNaturalist taxonomy, with its common name.
struct HigherTaxon: Sendable, Hashable {
    let id: Int
    let rank: TaxonRank
    let scientificName: String
    let localName: String?
    let englishName: String?

    var commonName: String? { localName ?? englishName }
    var displayName: String { commonName ?? scientificName }

    static func key(_ rank: TaxonRank, _ name: String) -> String { "\(rank.rawValue):\(name)" }
}

/// A position in the browse hierarchy: an animal group narrowed down by
/// class / order / family. The root (no group) contains every animal.
struct BrowseNode: Hashable, Sendable {
    struct Constraint: Hashable, Sendable {
        let rank: TaxonRank
        /// nil collects animals without a value at this rank.
        let value: String?
    }

    var group: AnimalGroup?
    var constraints: [Constraint] = []

    static let root = BrowseNode()

    func matches(_ animal: Animal) -> Bool {
        if let group, animal.group != group { return false }
        return constraints.allSatisfy { $0.rank.value(of: animal) == $0.value }
    }

    func child(rank: TaxonRank, value: String?) -> BrowseNode {
        var node = self
        node.constraints.append(Constraint(rank: rank, value: value))
        return node
    }

    /// One level of children below a node.
    struct Level {
        struct Child: Identifiable {
            let value: String?
            let animals: [Animal]
            /// Observations of all its animals in the region (for ordering).
            let observations: Int
            var id: String { value ?? "" }
        }

        let rank: TaxonRank
        let children: [Child]
    }

    /// The next level to show for the node's animals. Ranks with a single value
    /// (e.g. class Mammalia inside Mammals) are skipped. Returns nil when the
    /// animals should simply be listed: no further split, or only a few left.
    func nextLevel(for animals: [Animal]) -> Level? {
        guard animals.count > 12 else { return nil }
        let used = Set(constraints.map(\.rank))
        for rank in TaxonRank.allCases where !used.contains(rank) {
            let grouped = Dictionary(grouping: animals) { rank.value(of: $0) }
            guard grouped.count > 1 else { continue }
            // Most observed groups first, then the larger ones.
            let children = grouped
                .map { Level.Child(value: $0.key, animals: $0.value,
                                   observations: $0.value.reduce(0) { $0 + $1.regionObservationCount }) }
                .sorted {
                    ($0.observations, $0.animals.count, $1.value ?? "")
                        > ($1.observations, $1.animals.count, $0.value ?? "")
                }
            return Level(rank: rank, children: children)
        }
        return nil
    }
}

/// Items of one family, with its class and order, for lists sorted by taxonomy
/// (shown like "Mammals – Rodents – Squirrels").
struct TaxonomySection<Item>: Identifiable {
    let className: String?
    let order: String?
    let family: String?
    var items: [Item]

    var id: String { [className, order, family].map { $0 ?? "" }.joined(separator: "/") }

    /// Groups the items by class, order and family, in taxonomic order (scientific names,
    /// unknown ranks last). Items keep their order within a family.
    static func sections(_ items: [Item], animal: (Item) -> Animal) -> [TaxonomySection] {
        var sections: [String: TaxonomySection] = [:]
        for item in items {
            let a = animal(item)
            let section = TaxonomySection(className: a.className, order: a.order, family: a.family, items: [])
            sections[section.id, default: section].items.append(item)
        }
        // Unknown ranks sort after the named ones.
        func key(_ s: TaxonomySection) -> (Int, String, Int, String, Int, String) {
            (s.className == nil ? 1 : 0, s.className ?? "", s.order == nil ? 1 : 0, s.order ?? "",
             s.family == nil ? 1 : 0, s.family ?? "")
        }
        return sections.values.sorted { key($0) < key($1) }
    }
}

extension AnimalLibrary {
    /// "Class – Order – Family" with common names where the catalog has them.
    func taxonomyTitle<Item>(_ section: TaxonomySection<Item>) -> String {
        let names = [(TaxonRank.className, section.className), (.order, section.order), (.family, section.family)]
            .compactMap { rank, name in name.map { higherTaxon(rank, $0)?.displayName ?? $0 } }
        return names.isEmpty ? String(localized: "Unknown Classification") : names.joined(separator: " – ")
    }
}
