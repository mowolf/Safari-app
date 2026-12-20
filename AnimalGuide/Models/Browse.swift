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

    /// A list across groups by growth form, e.g. all trees (flowering plants and conifers).
    enum GrowthForm: Hashable, Sendable {
        case trees

        func matches(_ animal: Animal) -> Bool {
            switch self {
            case .trees: animal.isTree
            }
        }
    }

    var group: AnimalGroup?
    var growthForm: GrowthForm?
    var constraints: [Constraint] = []

    static let root = BrowseNode()

    func matches(_ animal: Animal) -> Bool {
        if let group, animal.group != group { return false }
        if let growthForm, !growthForm.matches(animal) { return false }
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

extension BrowseNode {
    /// A family is already the last heading used by the taxonomy sort.
    var supportsTaxonomySort: Bool { !constraints.contains { $0.rank == .family } }
}

struct AnimalTaxonomy: Hashable, Sendable {
    let group: AnimalGroup
    var className: String? = nil
    var order: String? = nil
    var family: String? = nil

    init(group: AnimalGroup, className: String? = nil, order: String? = nil, family: String? = nil) {
        self.group = group
        self.className = className
        self.order = order
        self.family = family
    }

    init(_ animal: Animal) {
        self.init(group: animal.group, className: animal.className, order: animal.order, family: animal.family)
    }
}

/// A section of animals sharing a group, class, order and family.
struct TaxonomySection<Item>: Identifiable {
    let taxonomy: AnimalTaxonomy
    let items: [Item]

    var id: AnimalTaxonomy { taxonomy }

    /// Keep input order within each family and put unidentified ranks last.
    static func sections(_ items: [Item], taxonomy: (Item) -> AnimalTaxonomy) -> [TaxonomySection] {
        let groups = Dictionary(grouping: items, by: taxonomy)
        let groupOrder = Dictionary(uniqueKeysWithValues: AnimalGroup.allCases.enumerated().map { ($1, $0) })
        func key(_ path: AnimalTaxonomy) -> (Int, String, Int, String, Int, String) {
            (path.className == nil ? 1 : 0, path.className ?? "", path.order == nil ? 1 : 0,
             path.order ?? "", path.family == nil ? 1 : 0, path.family ?? "")
        }
        return groups.keys.sorted { lhs, rhs in
            if lhs.group != rhs.group { return groupOrder[lhs.group, default: 0] < groupOrder[rhs.group, default: 0] }
            return key(lhs) < key(rhs)
        }.map { TaxonomySection(taxonomy: $0, items: groups[$0, default: []]) }
    }
}
