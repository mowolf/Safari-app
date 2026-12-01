import Foundation

/// Where an animal lives, to narrow the species list (e.g. only sea fish). Combines the
/// habitat data (birds, mammals, fish, amphibians) with the biomes of the animal's range.
/// Unlike the finder, a filter hides animals without data for it.
enum HabitatFilter: String, CaseIterable, Identifiable, Sendable {
    case forest, grassland, desert, freshwater, sea, coast, mountains, cold, town

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forest: String(localized: "Forest")
        case .grassland: String(localized: "Savanna and grassland")
        case .desert: String(localized: "Desert and dry scrub")
        case .freshwater: String(localized: "Rivers, lakes and wetlands")
        case .sea: String(localized: "Sea and reefs")
        case .coast: String(localized: "Coasts and mangroves")
        case .mountains: String(localized: "Mountains and rocks")
        case .cold: String(localized: "Tundra and ice")
        case .town: String(localized: "Towns and farmland")
        }
    }

    var symbol: String {
        switch self {
        case .forest: "tree.fill"
        case .grassland: "leaf.fill"
        case .desert: "sun.dust.fill"
        case .freshwater: "drop.fill"
        case .sea: "water.waves"
        case .coast: "beach.umbrella.fill"
        case .mountains: "mountain.2.fill"
        case .cold: "snowflake"
        case .town: "building.2.fill"
        }
    }

    private var habitats: Set<Habitat> {
        switch self {
        case .forest: [.forest, .woodland]
        case .grassland: [.grassland, .shrubland]
        case .desert: [.desert]
        case .freshwater: [.wetland, .freshwater]
        case .sea: [.sea, .reef]
        case .coast: [.coast]
        case .mountains: [.rock]
        case .cold: []
        case .town: [.urban]
        }
    }

    private var biomes: Set<Biome> {
        switch self {
        case .forest: [.tropicalForest, .dryForest, .temperateForest, .coniferForest, .taiga]
        case .grassland: [.savanna, .temperateGrassland, .montaneGrassland, .mediterranean]
        case .desert: [.desert]
        case .freshwater: [.floodedGrassland]
        case .sea: [.sea]
        case .coast: [.mangroves]
        case .mountains: [.montaneGrassland, .ice]
        case .cold: [.tundra, .ice]
        case .town: []
        }
    }

    /// Biomes need this share of the range to count (a little forest at the edge of a
    /// savanna range doesn't make a forest animal).
    static let biomeShare = 10

    func matches(_ traits: AnimalTraits?) -> Bool {
        guard let traits else { return false }
        if !habitats.isDisjoint(with: traits.habitats) { return true }
        var biomes = Set(traits.biomes(minimumShare: Self.biomeShare))
        // The land biomes of a fish's range say where its rivers run, not that it lives in
        // a forest; and its own habitat data (fresh or salt water) beats the range's biomes.
        if traits.lifestyle == [.water] {
            biomes = traits.habitats.isEmpty ? biomes.intersection([.sea]) : []
        }
        return !self.biomes.isDisjoint(with: biomes)
    }
}
