import Foundation

/// Kinds of place a person can tell apart in the field, shared by the finder and the
/// list filters. Each combines the habitat data (birds, mammals, fish, amphibians) with
/// the biomes of the animal's range.
enum Landscape: String, CaseIterable, Identifiable, Sendable {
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

    var habitats: Set<Habitat> {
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

    var biomes: Set<Biome> {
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

    /// The landscapes an animal's data places it in; empty when there is no data.
    static func landscapes(of traits: AnimalTraits, minimumShare: Int = biomeShare) -> Set<Landscape> {
        let habitats = Set(traits.habitats)
        var biomes = Set(traits.biomes(minimumShare: minimumShare))
        // The land biomes of a fish's range say where its rivers run, not that it lives in
        // a forest; and its own habitat data (fresh or salt water) beats the range's biomes.
        if traits.lifestyle == [.water] {
            biomes = habitats.isEmpty ? biomes.intersection([.sea]) : []
        }
        return Set(allCases.filter { !$0.habitats.isDisjoint(with: habitats) || !$0.biomes.isDisjoint(with: biomes) })
    }
}

extension Lifestyle {
    /// The choices offered in the finder and the list filters; burrowers count as ground animals.
    static let filterOptions: [Lifestyle] = [.ground, .trees, .water, .air]

    /// An animal's ways of life as the filters see them.
    static func filterValues(of traits: AnimalTraits, group: AnimalGroup?) -> Set<Lifestyle> {
        var lifestyle = Set(traits.lifestyle.map { $0 == .underground ? .ground : $0 })
        if group == .birds { lifestyle.insert(.air) }
        return lifestyle
    }
}
