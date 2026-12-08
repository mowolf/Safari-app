import Foundation

/// Kinds of place a person can tell apart in the field. Each combines the bird and
/// mammal habitat data with the biomes of the animal's range.
enum Landscape: String, CaseIterable, Identifiable, Sendable {
    case forest, grassland, desert, water, coast, mountains, cold, town

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forest: String(localized: "Forest")
        case .grassland: String(localized: "Savanna and grassland")
        case .desert: String(localized: "Desert and dry scrub")
        case .water: String(localized: "Rivers, lakes and wetlands")
        case .coast: String(localized: "Coast and sea")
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
        case .water: "drop.fill"
        case .coast: "water.waves"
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
        case .water: [.wetland, .freshwater]
        case .coast: [.coast, .sea, .reef]
        case .mountains: [.rock]
        case .cold: []
        case .town: [.urban]
        }
    }

    var biomes: Set<Biome> {
        switch self {
        case .forest: [.tropicalForest, .dryForest, .temperateForest, .coniferForest, .taiga, .mangroves]
        case .grassland: [.savanna, .temperateGrassland, .montaneGrassland, .floodedGrassland, .mediterranean]
        case .desert: [.desert]
        case .water: [.floodedGrassland, .mangroves]
        case .coast: [.mangroves, .sea]
        case .mountains: [.montaneGrassland, .ice]
        case .cold: [.tundra, .ice]
        case .town: []
        }
    }
}

/// What the user remembers about an animal they saw.
struct FinderCriteria: Hashable {
    var location: LocationMatch?
    var group: AnimalGroup?
    var sizes: Set<SizeClass> = []
    var colors: Set<AnimalColor> = []
    var patterns: Set<AnimalPattern> = []
    var landscapes: Set<Landscape> = []
    var lifestyle: Set<Lifestyle> = []
    var activity: Set<Activity> = []
    /// For "Find Similar Animals": this animal is left out and its relatives rank higher.
    var relatedTo: Animal?

    var isEmpty: Bool { self == FinderCriteria() }

    /// Number of chosen features besides the group.
    var featureCount: Int {
        [location != nil, !sizes.isEmpty, !colors.isEmpty, !patterns.isEmpty, !landscapes.isEmpty,
         !lifestyle.isEmpty, !activity.isEmpty].filter { $0 }.count
    }
}

extension FinderCriteria {
    /// The features of an animal, to find animals that look and live like it. Colours and
    /// landscapes match when any of them is shared, so animals similar in part still show.
    init(similarTo animal: Animal, traits: AnimalTraits?) {
        self.init()
        group = animal.group
        relatedTo = animal
        guard let traits else { return }
        if let size = traits.sizeClass(for: animal.group) { sizes = [size] }
        colors = Set(traits.colors)
        patterns = Set(traits.patterns)
        let biomes = Set(traits.biomes(minimumShare: AnimalFinder.biomeShare))
        landscapes = Set(Landscape.allCases.filter {
            !$0.habitats.isDisjoint(with: traits.habitats) || !$0.biomes.isDisjoint(with: biomes)
        })
        // The finder offers ground, trees, water and air; burrowers count as ground animals.
        lifestyle = Set(traits.lifestyle.map { $0 == .underground ? .ground : $0 })
        activity = Set(traits.activity)
    }
}

/// Ranks the animals of a region against the chosen features. Missing data never
/// rules an animal out (most insects have no size, many animals no colours); it only
/// ranks it below animals whose data confirms the features.
struct AnimalFinder {
    struct Result: Identifiable {
        let animal: Animal
        /// Confirmed features (colours count once per matching colour).
        let score: Int
        /// Features the catalog has no data for, or whose typical behaviour differs.
        let unknown: Int
        /// Bonus for close relatives of the animal in `relatedTo`.
        var relatedness: Double = 0
        var id: Int { animal.id }
        var isConfirmed: Bool { unknown == 0 }

        /// Feature points plus a bonus for animals often seen in the selected regions, so
        /// that among similar matches the one you are likely to meet comes first.
        var rank: Double { Double(score) + AnimalFinder.commonnessBonus(animal) + relatedness }
    }

    /// Up to `maxCommonnessBonus` points, growing with the logarithm of the iNaturalist
    /// observations in the selected regions: 10 → 0.5, 100 → 1, 1,000 → 1.5, 10,000+ → 2.
    /// A very common animal can outrank a rare one that matches one feature better, but
    /// not one that matches two features better.
    static let maxCommonnessBonus = 2.0

    static func commonnessBonus(_ animal: Animal) -> Double {
        min(maxCommonnessBonus, log10(1 + Double(animal.regionObservationCount)) / 2)
    }

    /// Points for sharing the genus, family, order or class with the animal searched from.
    /// Relatives come first: for an African elephant, the forest and Asian elephants lead,
    /// ahead of zebras that match the features just as well.
    static func relatedness(_ animal: Animal, to other: Animal) -> Double {
        func same(_ a: String?, _ b: String?) -> Bool { a != nil && a == b }
        if same(animal.genus, other.genus) { return 5 }
        if same(animal.family, other.family) { return 4 }
        if same(animal.order, other.order) { return 2 }
        if same(animal.className, other.className) { return 0.5 }
        return 0
    }

    /// In a similar-animals search a feature without data, or with differing typical
    /// behaviour (a day-active vs a twilight-active elephant), costs this much instead of
    /// moving the animal below every complete match.
    static let similarUnknownPenalty = 0.5

    /// Biomes need this share of the range to count.
    static let biomeShare = 5

    private enum Verdict {
        case match(Int)
        case unknown
        case mismatch
    }

    let criteria: FinderCriteria

    /// `animals` in catalog order (most observed first); ties keep that order.
    func results(for animals: [Animal], traits: [Int: AnimalTraits]) -> [Result] {
        var results: [(offset: Int, result: Result)] = []
        for (offset, animal) in animals.enumerated() {
            if let group = criteria.group, animal.group != group { continue }
            if animal.id == criteria.relatedTo?.id { continue }
            guard var result = evaluate(animal, traits[animal.id]) else { continue }
            if let related = criteria.relatedTo {
                result.relatedness = Self.relatedness(animal, to: related)
                    - Self.similarUnknownPenalty * Double(result.unknown)
            }
            results.append((offset, result))
        }
        if criteria.relatedTo != nil {
            // One ranking: closeness counts, not whether every feature is confirmed.
            results.sort {
                $0.result.rank != $1.result.rank ? $0.result.rank > $1.result.rank : $0.offset < $1.offset
            }
            return results.map(\.result)
        }
        results.sort {
            if $0.result.isConfirmed != $1.result.isConfirmed { return $0.result.isConfirmed }
            if $0.result.rank != $1.result.rank { return $0.result.rank > $1.result.rank }
            if $0.result.unknown != $1.result.unknown { return $0.result.unknown < $1.result.unknown }
            return $0.offset < $1.offset
        }
        return results.map(\.result)
    }

    /// How many animals a search finds, and how many of them confirm every feature.
    struct Tally: Hashable, Sendable {
        var total = 0
        var confirmed = 0
    }

    /// The counts of `results(for:traits:)` without ranking the animals.
    func tally(for animals: [Animal], traits: [Int: AnimalTraits]) -> Tally {
        var tally = Tally()
        for animal in animals {
            if let group = criteria.group, animal.group != group { continue }
            if animal.id == criteria.relatedTo?.id { continue }
            guard let result = evaluate(animal, traits[animal.id]) else { continue }
            tally.total += 1
            if result.isConfirmed { tally.confirmed += 1 }
        }
        return tally
    }

    private func evaluate(_ animal: Animal, _ traits: AnimalTraits?) -> Result? {
        let traits = traits ?? AnimalTraits()
        var verdicts: [Verdict] = []
        if let location = criteria.location { verdicts.append(self.location(location, animal, traits)) }
        if !criteria.sizes.isEmpty { verdicts.append(size(animal, traits)) }
        if !criteria.colors.isEmpty { verdicts.append(colors(traits)) }
        if !criteria.patterns.isEmpty { verdicts.append(patterns(traits)) }
        if !criteria.landscapes.isEmpty { verdicts.append(landscape(traits)) }
        if !criteria.lifestyle.isEmpty { verdicts.append(lifestyle(animal, traits)) }
        if !criteria.activity.isEmpty { verdicts.append(activity(traits)) }

        var score = 0
        var unknown = 0
        for verdict in verdicts {
            switch verdict {
            case .mismatch: return nil
            case .unknown: unknown += 1
            case .match(let points): score += points
            }
        }
        return Result(animal: animal, score: score, unknown: unknown)
    }

    private func location(_ location: LocationMatch, _ animal: Animal, _ traits: AnimalTraits) -> Verdict {
        if location.taxonIDs.contains(animal.id) { return .match(2) }
        // Every range map has biomes, so an animal without them has no range map: it lives
        // in the region by observations only and might well live at the point too.
        return traits.biomes.isEmpty ? .unknown : .mismatch
    }

    private func size(_ animal: Animal, _ traits: AnimalTraits) -> Verdict {
        guard let size = traits.sizeClass(for: animal.group) else { return .unknown }
        if criteria.sizes.contains(size) { return .match(2) }
        // Sizes are hard to judge in the field: one class off still counts, weakly.
        let near = criteria.sizes.contains { abs($0.rawValue - size.rawValue) == 1 }
        if near { return .match(0) }
        // An insect can look much smaller with its wings folded.
        return traits.wingspanForSize(in: animal.group) != nil ? .unknown : .mismatch
    }

    private func colors(_ traits: AnimalTraits) -> Verdict {
        guard !traits.colors.isEmpty else { return .unknown }
        let shared = criteria.colors.intersection(traits.colors).count
        if shared > 0 { return .match(shared) }
        // Illustrations can miss hues, and the male palette can differ from the female's.
        return traits.hasMaleOnlyColors || traits.sources.contains("Han et al. 2026") ? .unknown : .mismatch
    }

    private func patterns(_ traits: AnimalTraits) -> Verdict {
        // Descriptions mention patterns only when there are some, so absence proves nothing.
        criteria.patterns.isDisjoint(with: traits.patterns) ? .unknown : .match(1)
    }

    private func landscape(_ traits: AnimalTraits) -> Verdict {
        let biomes = Set(traits.biomes(minimumShare: Self.biomeShare))
        let habitats = Set(traits.habitats)
        guard !biomes.isEmpty || !habitats.isEmpty else { return .unknown }
        let matches = criteria.landscapes.contains {
            !$0.habitats.isDisjoint(with: habitats) || !$0.biomes.isDisjoint(with: biomes)
        }
        if matches { return .match(1) }
        // Towns and farmland are only recorded for birds: never rule animals out for it.
        return criteria.landscapes == [.town] ? .unknown : .mismatch
    }

    private func lifestyle(_ animal: Animal, _ traits: AnimalTraits) -> Verdict {
        if criteria.lifestyle.contains(.air), animal.group == .birds { return .match(1) }
        guard !traits.lifestyle.isEmpty else { return .unknown }
        var lifestyle = Set(traits.lifestyle)
        if lifestyle.contains(.underground) { lifestyle.insert(.ground) }
        // Typical behaviour only: a leopard recorded as ground-dwelling still rests in
        // trees, so a contradiction makes the animal a possible match, not no match.
        return criteria.lifestyle.isDisjoint(with: lifestyle) ? .unknown : .match(1)
    }

    private func activity(_ traits: AnimalTraits) -> Verdict {
        guard !traits.activity.isEmpty else { return .unknown }
        // "Nocturnal" lions are seen by day on every safari: never rule animals out for it.
        return criteria.activity.isDisjoint(with: traits.activity) ? .unknown : .match(1)
    }
}

/// One choice in the finder (a tile or colour swatch), to preview what choosing it would do.
enum FinderOption: Hashable, Sendable {
    case group(AnimalGroup)
    case color(AnimalColor)
    case pattern(AnimalPattern)
    case landscape(Landscape)
    case lifestyle(Lifestyle)
    case activity(Activity)

    func isSelected(in criteria: FinderCriteria) -> Bool {
        switch self {
        case .group(let group): criteria.group == group
        case .color(let color): criteria.colors.contains(color)
        case .pattern(let pattern): criteria.patterns.contains(pattern)
        case .landscape(let landscape): criteria.landscapes.contains(landscape)
        case .lifestyle(let lifestyle): criteria.lifestyle.contains(lifestyle)
        case .activity(let activity): criteria.activity.contains(activity)
        }
    }

    /// The criteria with this option switched on or off (another group is replaced).
    func toggled(in criteria: FinderCriteria) -> FinderCriteria {
        var criteria = criteria
        switch self {
        case .group(let group): criteria.group = criteria.group == group ? nil : group
        case .color(let color): criteria.colors.formSymmetricDifference([color])
        case .pattern(let pattern): criteria.patterns.formSymmetricDifference([pattern])
        case .landscape(let landscape): criteria.landscapes.formSymmetricDifference([landscape])
        case .lifestyle(let lifestyle): criteria.lifestyle.formSymmetricDifference([lifestyle])
        case .activity(let activity): criteria.activity.formSymmetricDifference([activity])
        }
        return criteria
    }
}

/// What choosing each option not yet chosen would do to the finder's matches.
struct FinderPreview: Sendable {
    struct Effect: Sendable {
        /// Best matches (animals that confirm every feature) with the option chosen.
        let confirmed: Int
        /// Choosing it would not change the matches, would leave none, or no animal
        /// confirms it (all would only stay possible matches).
        let isUseless: Bool
    }

    let effects: [FinderOption: Effect]

    init(criteria: FinderCriteria, options: [FinderOption], animals: [Animal], traits: [Int: AnimalTraits]) {
        let current = AnimalFinder(criteria: criteria).tally(for: animals, traits: traits)
        var effects: [FinderOption: Effect] = [:]
        for option in options where !option.isSelected(in: criteria) {
            let tally = AnimalFinder(criteria: option.toggled(in: criteria)).tally(for: animals, traits: traits)
            let isUseless = tally.total == 0 || tally == current || (tally.confirmed == 0 && current.confirmed > 0)
            effects[option] = Effect(confirmed: tally.confirmed, isUseless: isUseless)
        }
        self.effects = effects
    }
}
