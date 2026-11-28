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
