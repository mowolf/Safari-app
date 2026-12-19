import SwiftUI

/// What an animal looks like and how it lives, from `taxon_trait` (built by
/// `DataPipeline/build_traits.py`). Every field is optional: coverage depends on the
/// animal group (size, diet and activity are mostly known for vertebrates only).
struct AnimalTraits: Hashable, Sendable {
    var massGrams: Double?
    var lengthCentimeters: Double?
    var lengthKind: LengthKind?
    var wingspanCentimeters: Double?
    var sexSize: SexSizeDifference?
    var sexLooks: SexLooks?
    /// Main colour first.
    var colors: [AnimalColor] = []
    /// Illustration palettes for the sexes and named forms, loaded on the animal page.
    var plumageVariants: [PlumageVariant] = []
    var patterns: [AnimalPattern] = []
    var habitats: [Habitat] = []
    var lifestyle: [Lifestyle] = []
    var activity: [Activity] = []
    /// Main food first.
    var diet: [Diet] = []
    var migration: Migration?
    /// Share of the range in each biome, largest first.
    var biomes: [BiomeShare] = []

    // How it lives and breeds (life history datasets; mostly vertebrates).
    /// Maximum recorded lifespan (often from captivity).
    var lifespanYears: Double?
    /// Young or eggs per litter or clutch, on average.
    var young: Double?
    var broodsPerYear: Double?
    var gestationDays: Double?
    var incubationDays: Double?
    /// Age at sexual maturity.
    var maturityDays: Double?
    /// Usual social group size (mammals).
    var groupSize: Double?
    var homeRangeSquareKilometers: Double?
    var birth: BirthMode?
    /// Depth range in metres (fish).
    var depthRange: ClosedRange<Double>?
    var danger: Danger?
    var redListStatus: RedListStatus?
    var weaningDays: Double?
    /// Hibernates or goes into torpor (mammals; nil when unknown).
    var hibernates: Bool?
    /// Elevation range in metres (mammals).
    var elevationRange: ClosedRange<Double>?
    /// Dense, semi-open or open habitat (birds).
    var openness: HabitatOpenness?
    /// How it nests (birds).
    var nest: Nest?
    var socialSystem: SocialSystem?
    var parentalCare: ParentalCare?
    var lifeCycle: LifeCycle?
    /// What larvae, caterpillars, nymphs or tadpoles eat, when it differs from the adults.
    var larvalDiet: [Diet] = []
    /// From egg to adult.
    var developmentDays: Double?
    /// How long the adult stage lives (insects).
    var adultLifespanDays: Double?
    /// Usual lifespan in the wild.
    var typicalLifespanYears: Double?
    var habitatMoisture: HabitatMoisture?
    var habitatLight: HabitatLight?
    /// Short notes read from Wikipedia, in the app's language (only for a single animal).
    var notes: [AnimalNote] = []

    var sources: [String] = []

    var hasMaleOnlyColors: Bool { sources.contains("OdonTraits Europe (male colours)") }

    var isEmpty: Bool {
        massGrams == nil && lengthCentimeters == nil && wingspanCentimeters == nil && sexSize == nil
            && sexLooks == nil && colors.isEmpty && plumageVariants.isEmpty && patterns.isEmpty
            && habitats.isEmpty && lifestyle.isEmpty
            && activity.isEmpty && diet.isEmpty && migration == nil && biomes.isEmpty && !hasLifeHistory
            && depthRange == nil && danger == nil && redListStatus == nil && elevationRange == nil && openness == nil
            && nest == nil && socialSystem == nil && lifeCycle == nil && larvalDiet.isEmpty && notes.isEmpty
            && habitatMoisture == nil && habitatLight == nil
    }

    var hasLifeHistory: Bool {
        lifespanYears != nil || young != nil || gestationDays != nil || incubationDays != nil
            || maturityDays != nil || groupSize != nil || homeRangeSquareKilometers != nil || birth != nil
            || weaningDays != nil || hibernates == true || parentalCare != nil || developmentDays != nil
            || adultLifespanDays != nil || typicalLifespanYears != nil
    }

    /// Biomes covering at least `minimumShare` % of the range.
    func biomes(minimumShare: Int) -> [Biome] {
        biomes.filter { $0.percent >= minimumShare }.map(\.biome)
    }

    /// Rough size class within the animal's group (a "large" bird is goose-sized,
    /// a "large" insect is a big beetle).
    func sizeClass(for group: AnimalGroup) -> SizeClass? {
        let scale = SizeClass.Scale(group: group)
        if let thresholds = scale.massThresholds, let massGrams {
            return SizeClass.classify(massGrams, thresholds)
        }
        if let lengthCentimeters {
            return SizeClass.classify(lengthCentimeters, scale.lengthThresholds)
        }
        if let genericSizeMass {
            return SizeClass.classify(genericSizeMass, SizeClass.Scale.genericMass)
        }
        if let wingspan = wingspanForSize(in: group) {
            return SizeClass.classify(wingspan, SizeClass.Scale.insectWingspan)
        }
        return nil
    }

    func wingspanForSize(in group: AnimalGroup) -> Double? {
        guard group == .insects, lengthCentimeters == nil, genericSizeMass == nil,
              let wingspanCentimeters, wingspanCentimeters > 0, wingspanCentimeters.isFinite else { return nil }
        return wingspanCentimeters
    }

    /// Published AnimalTraits weights use group-specific scales where available.
    private var genericSizeMass: Double? {
        sources.contains("AnimalTraits") ? nil : massGrams
    }
}

extension AnimalTraits {
    /// Parses the comma lists stored in the database, skipping unknown codes.
    static func list<T: RawRepresentable>(_ text: String?) -> [T] where T.RawValue == String {
        guard let text, !text.isEmpty else { return [] }
        return text.split(separator: ",").compactMap { T(rawValue: String($0)) }
    }

    /// "savanna:62,desert:20" → biome shares.
    static func biomeShares(_ text: String?) -> [BiomeShare] {
        guard let text, !text.isEmpty else { return [] }
        return text.split(separator: ",").compactMap { part in
            let pieces = part.split(separator: ":")
            guard pieces.count == 2, let biome = Biome(rawValue: String(pieces[0])), let percent = Int(pieces[1])
            else { return nil }
            return BiomeShare(biome: biome, percent: percent)
        }
    }
}

struct BiomeShare: Hashable, Sendable {
    let biome: Biome
    let percent: Int
}

// MARK: - Size

enum LengthKind: String, Sendable {
    case total, body, svl, standard, fork

    var title: String {
        switch self {
        case .total: String(localized: "Length")
        case .body: String(localized: "Head and body")
        case .svl: String(localized: "Snout to vent")
        case .standard: String(localized: "Length without tail fin")
        case .fork: String(localized: "Length to tail fork")
        }
    }
}

enum SizeClass: Int, CaseIterable, Identifiable, Sendable, Comparable {
    case tiny, small, medium, large, huge

    var id: Int { rawValue }

    static func < (lhs: SizeClass, rhs: SizeClass) -> Bool { lhs.rawValue < rhs.rawValue }

    static func classify(_ value: Double, _ thresholds: [Double]) -> SizeClass {
        let index = thresholds.firstIndex { value < $0 } ?? thresholds.count
        return SizeClass(rawValue: index) ?? .huge
    }

    var title: String {
        switch self {
        case .tiny: String(localized: "Tiny")
        case .small: String(localized: "Small")
        case .medium: String(localized: "Medium")
        case .large: String(localized: "Large")
        case .huge: String(localized: "Very Large")
        }
    }

    /// A familiar comparison for the size class within a group.
    func example(for group: AnimalGroup?) -> String? {
        guard let group else { return nil }
        let examples: [String]
        switch group {
        case .birds:
            examples = [String(localized: "Sparrow or smaller"), String(localized: "Thrush to starling"),
                        String(localized: "Pigeon to crow"), String(localized: "Duck to eagle"),
                        String(localized: "Goose or bigger")]
        case .mammals:
            examples = [String(localized: "Mouse-sized"), String(localized: "Rat to cat"),
                        String(localized: "Fox to dog"), String(localized: "Antelope to lion"),
                        String(localized: "Buffalo or bigger")]
        case .insects, .arachnids:
            examples = ["< 5 mm", "5–15 mm", "1.5–4 cm", "4–8 cm", "> 8 cm"]
        case .molluscs, .other, .floweringPlants, .conifers, .ferns, .mosses, .fungi, .lichens:
            examples = ["< 1 cm", "1–5 cm", "5–20 cm", "20 cm – 1 m", "> 1 m"]
        case .reptiles, .amphibians, .fish:
            examples = ["< 5 cm", "5–20 cm", "20–60 cm", "60 cm – 2 m", "> 2 m"]
        }
        return examples[rawValue]
    }

    var insectWingspanExample: String {
        ["< 1.5 cm", "1.5–3 cm", "3–6 cm", "6–12 cm", "≥ 12 cm"][rawValue]
    }

    /// Upper bounds of each class (tiny < t[0] ≤ small < t[1] …).
    struct Scale {
        let massThresholds: [Double]?
        let lengthThresholds: [Double]

        static let genericMass: [Double] = [10, 200, 5_000, 100_000]
        static let insectWingspan: [Double] = [1.5, 3, 6, 12]

        init(group: AnimalGroup) {
            switch group {
            case .birds:
                massThresholds = [25, 120, 600, 3_000]
                lengthThresholds = [13, 25, 45, 80]
            case .mammals:
                massThresholds = [100, 5_000, 40_000, 400_000]
                lengthThresholds = [10, 45, 100, 220]
            case .insects, .arachnids:
                massThresholds = nil
                lengthThresholds = [0.5, 1.5, 4, 8]
            case .molluscs, .other, .floweringPlants, .conifers, .ferns, .mosses, .fungi, .lichens:
                massThresholds = nil
                lengthThresholds = [1, 5, 20, 100]
            case .reptiles, .amphibians, .fish:
                massThresholds = nil
                lengthThresholds = [5, 20, 60, 200]
            }
        }
    }
}

// MARK: - Sex differences

enum SexSizeDifference: String, Sendable {
    case maleLarger = "male_larger"
    case femaleLarger = "female_larger"
    case similar

    var title: String {
        switch self {
        case .maleLarger: String(localized: "Males are larger")
        case .femaleLarger: String(localized: "Females are larger")
        case .similar: String(localized: "Both sexes are about the same size")
        }
    }
}

enum SexLooks: String, Sendable {
    case different, similar

    var title: String {
        switch self {
        case .different: String(localized: "Males and females look different")
        case .similar: String(localized: "Males and females look alike")
        }
    }
}

// MARK: - Appearance

struct PlumageVariant: Hashable, Sendable {
    enum Sex: String, Sendable {
        case male, female

        var title: String {
            switch self {
            case .male: String(localized: "Male")
            case .female: String(localized: "Female")
            }
        }
    }

    let sex: Sex?
    let morph: String?
    let colors: [AnimalColor]

    var title: String {
        [sex?.title, morph.map(Self.morphTitle)].compactMap { $0 }.joined(separator: " · ")
    }

    private static func morphTitle(_ morph: String) -> String {
        switch morph.lowercased() {
        case "breeding": String(localized: "Breeding Plumage")
        case "non-breeding": String(localized: "Nonbreeding Plumage")
        case "dark morph": String(localized: "Dark Morph")
        case "light morph": String(localized: "Light Morph")
        default: "\(morph.prefix(1).uppercased())\(morph.dropFirst())"
        }
    }
}

enum AnimalColor: String, CaseIterable, Identifiable, Sendable {
    case black, white, grey, brown, orange, red, yellow, green, blue, purple, pink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .black: String(localized: "Black")
        case .white: String(localized: "White")
        case .grey: String(localized: "Grey")
        case .brown: String(localized: "Brown")
        case .orange: String(localized: "Orange")
        case .red: String(localized: "Red")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        }
    }

    var swatch: Color {
        switch self {
        case .black: Color(white: 0.1)
        case .white: .white
        case .grey: .gray
        case .brown: .brown
        case .orange: .orange
        case .red: .red
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        }
    }
}

enum AnimalPattern: String, CaseIterable, Identifiable, Sendable {
    case spots, stripes, bands, mottled, iridescent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spots: String(localized: "Spots")
        case .stripes: String(localized: "Stripes")
        case .bands: String(localized: "Bands or Bars")
        case .mottled: String(localized: "Mottled")
        case .iridescent: String(localized: "Shiny or Metallic")
        }
    }

    var symbol: String {
        switch self {
        case .spots: "circle.grid.3x3.fill"
        case .stripes: "line.3.horizontal"
        case .bands: "align.vertical.center"
        case .mottled: "aqi.medium"
        case .iridescent: "sparkles"
        }
    }
}

// MARK: - Where and how it lives

enum Habitat: String, CaseIterable, Sendable {
    case forest, woodland, shrubland, grassland, desert, rock, wetland, freshwater, coast, sea, reef, urban

    var title: String {
        switch self {
        case .forest: String(localized: "Forest")
        case .woodland: String(localized: "Woodland")
        case .shrubland: String(localized: "Shrubland")
        case .grassland: String(localized: "Grassland")
        case .desert: String(localized: "Desert")
        case .rock: String(localized: "Rocky areas")
        case .wetland: String(localized: "Wetlands")
        case .freshwater: String(localized: "Rivers and lakes")
        case .coast: String(localized: "Coasts")
        case .sea: String(localized: "Open sea")
        case .reef: String(localized: "Reefs")
        case .urban: String(localized: "Towns and farmland")
        }
    }
}

enum Biome: String, CaseIterable, Sendable {
    case tropicalForest = "tropical_forest"
    case dryForest = "dry_forest"
    case temperateForest = "temperate_forest"
    case coniferForest = "conifer_forest"
    case taiga
    case savanna
    case temperateGrassland = "temperate_grassland"
    case floodedGrassland = "flooded_grassland"
    case montaneGrassland = "montane_grassland"
    case tundra
    case mediterranean
    case desert
    case mangroves
    case ice
    case sea
    // The waters of freshwater animals (FishBase or habitat data, not measured on the
    // range map: see DataPipeline/aquatic_biomes.py).
    case river
    case lake
    case freshwater

    /// Measured as a share of the range map; the freshwater ones are split evenly instead.
    var isMeasured: Bool { ![.river, .lake, .freshwater].contains(self) }

    var title: String {
        switch self {
        case .tropicalForest: String(localized: "Tropical rainforest")
        case .dryForest: String(localized: "Tropical dry forest")
        case .temperateForest: String(localized: "Temperate forest")
        case .coniferForest: String(localized: "Conifer forest")
        case .taiga: String(localized: "Taiga")
        case .savanna: String(localized: "Savanna")
        case .temperateGrassland: String(localized: "Steppe and prairie")
        case .floodedGrassland: String(localized: "Flooded grassland")
        case .montaneGrassland: String(localized: "Mountain grassland")
        case .tundra: String(localized: "Tundra")
        case .mediterranean: String(localized: "Mediterranean scrub")
        case .desert: String(localized: "Desert and dry scrub")
        case .mangroves: String(localized: "Mangroves")
        case .ice: String(localized: "Rock and ice")
        case .sea: String(localized: "Sea")
        case .river: String(localized: "Rivers")
        case .lake: String(localized: "Lakes")
        case .freshwater: String(localized: "Rivers and lakes")
        }
    }

    var color: Color {
        switch self {
        case .tropicalForest: .green
        case .dryForest: .mint
        case .temperateForest: Color(red: 0.3, green: 0.6, blue: 0.3)
        case .coniferForest, .taiga: Color(red: 0.15, green: 0.45, blue: 0.35)
        case .savanna: Color(red: 0.85, green: 0.7, blue: 0.3)
        case .temperateGrassland: Color(red: 0.7, green: 0.75, blue: 0.35)
        case .floodedGrassland: .teal
        case .montaneGrassland: Color(red: 0.6, green: 0.55, blue: 0.4)
        case .tundra: Color(red: 0.6, green: 0.7, blue: 0.75)
        case .mediterranean: Color(red: 0.75, green: 0.55, blue: 0.35)
        case .desert: Color(red: 0.9, green: 0.6, blue: 0.35)
        case .mangroves: Color(red: 0.3, green: 0.55, blue: 0.5)
        case .ice: Color(white: 0.75)
        case .sea: .blue
        case .river: .cyan
        case .lake: .indigo
        case .freshwater: Color(red: 0.2, green: 0.55, blue: 0.85)
        }
    }
}

enum Lifestyle: String, CaseIterable, Identifiable, Sendable {
    case ground, trees, water, air, underground

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ground: String(localized: "On the ground")
        case .trees: String(localized: "In trees and bushes")
        case .water: String(localized: "In or on water")
        case .air: String(localized: "In the air")
        case .underground: String(localized: "Underground")
        }
    }

    var symbol: String {
        switch self {
        case .ground: "figure.walk"
        case .trees: "tree.fill"
        case .water: "water.waves"
        case .air: "wind"
        case .underground: "square.stack.3d.down.forward.fill"
        }
    }
}

enum Activity: String, CaseIterable, Identifiable, Sendable {
    case day, twilight, night

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: String(localized: "By day")
        case .twilight: String(localized: "At dawn and dusk")
        case .night: String(localized: "At night")
        }
    }

    var symbol: String {
        switch self {
        case .day: "sun.max.fill"
        case .twilight: "sun.horizon.fill"
        case .night: "moon.stars.fill"
        }
    }
}

enum Diet: String, CaseIterable, Sendable {
    case invertebrates, vertebrates, fish, carrion, fruit, seeds, nectar, pollen, plants, plankton, fungi, detritus, blood,
         omnivore

    var title: String {
        switch self {
        case .invertebrates: String(localized: "Insects and other invertebrates")
        case .vertebrates: String(localized: "Mice, birds and other vertebrates")
        case .fish: String(localized: "Fish")
        case .carrion: String(localized: "Carrion")
        case .fruit: String(localized: "Fruit")
        case .seeds: String(localized: "Seeds")
        case .nectar: String(localized: "Nectar")
        case .pollen: String(localized: "Pollen")
        case .plants: String(localized: "Leaves, grass and other plants")
        case .plankton: String(localized: "Plankton")
        case .fungi: String(localized: "Fungi")
        case .detritus: String(localized: "Dung and decaying matter")
        case .blood: String(localized: "Blood")
        case .omnivore: String(localized: "A bit of everything")
        }
    }
}

enum Migration: Int, Sendable {
    case sedentary = 1, partial, migratory

    var title: String {
        switch self {
        case .sedentary: String(localized: "Stays all year")
        case .partial: String(localized: "Some populations migrate")
        case .migratory: String(localized: "Migratory")
        }
    }
}

// MARK: - Life history

enum BirthMode: String, Sendable {
    case eggs, live, larvae

    var title: String {
        switch self {
        case .eggs: String(localized: "Lays eggs")
        case .live: String(localized: "Gives birth to live young")
        case .larvae: String(localized: "Eggs hatch into larvae or tadpoles")
        }
    }
}

enum SocialSystem: String, Sendable {
    case solitary, pairs, groups, colonies

    var title: String {
        switch self {
        case .solitary: String(localized: "Mostly alone")
        case .pairs: String(localized: "In pairs")
        case .groups: String(localized: "In groups")
        case .colonies: String(localized: "In colonies")
        }
    }
}

enum ParentalCare: String, Sendable {
    case none, female, male, both, cooperative

    var title: String {
        switch self {
        case .none: String(localized: "No care after laying or birth")
        case .female: String(localized: "The mother looks after the young")
        case .male: String(localized: "The father looks after the young")
        case .both: String(localized: "Both parents look after the young")
        case .cooperative: String(localized: "Helpers in the group raise the young with the parents")
        }
    }
}

enum LifeCycle: String, Sendable {
    case complete, incomplete, direct

    var title: String {
        switch self {
        case .complete: String(localized: "Egg, larva, pupa, adult")
        case .incomplete: String(localized: "Egg, nymph, adult")
        case .direct: String(localized: "Young look like small adults")
        }
    }
}

/// A short note about an animal, read from Wikipedia (`taxon_note`).
struct AnimalNote: Hashable, Sendable {
    enum Kind: String, Sendable {
        case sexes, defence, behaviour, notable

        var symbol: String {
            switch self {
            case .sexes: "circle.and.line.horizontal"
            case .defence: "shield.lefthalf.filled"
            case .behaviour: "pawprint"
            case .notable: "sparkles"
            }
        }
    }

    let kind: Kind
    let text: String
}

/// How a bird nests (global bird nest database): stored as "parasite", "mound", or nest
/// types followed by sites ("cup,trees,shrubs").
struct Nest: Hashable, Sendable {
    enum Kind: String, Sendable {
        case scrape, platform, cup, dome, tunnel, excavated, cavity, hanging

        var title: String {
            switch self {
            case .scrape: String(localized: "Scrape on the ground")
            case .platform: String(localized: "Platform nest")
            case .cup: String(localized: "Cup nest")
            case .dome: String(localized: "Domed nest")
            case .tunnel: String(localized: "Domed nest with entrance tunnel")
            case .excavated: String(localized: "Hole it digs itself")
            case .cavity: String(localized: "Existing hole")
            case .hanging: String(localized: "Hanging nest")
            }
        }
    }

    enum Site: String, Sendable {
        case ground, trees, shrubs, cliffs, burrow, water, termite

        var title: String {
            switch self {
            case .ground: String(localized: "on the ground")
            case .trees: String(localized: "in trees")
            case .shrubs: String(localized: "in bushes, reeds or grass")
            case .cliffs: String(localized: "on cliffs, banks or buildings")
            case .burrow: String(localized: "underground")
            case .water: String(localized: "on water")
            case .termite: String(localized: "in termite or ant nests")
            }
        }
    }

    var isBroodParasite = false
    var isMound = false
    var kinds: [Kind] = []
    var sites: [Site] = []

    init?(_ text: String?) {
        guard let text, !text.isEmpty else { return nil }
        let codes = text.split(separator: ",").map(String.init)
        isBroodParasite = codes.contains("parasite")
        isMound = codes.contains("mound")
        kinds = codes.compactMap(Kind.init(rawValue:))
        // "Hanging" describes the type; a hanging nest is also a cup or dome, so list it last.
        if kinds.count > 1, let index = kinds.firstIndex(of: .hanging) {
            kinds.append(kinds.remove(at: index))
        }
        sites = codes.compactMap(Site.init(rawValue:))
        if !isBroodParasite && !isMound && kinds.isEmpty && sites.isEmpty { return nil }
    }

    /// One or two lines for the animal page.
    var lines: [String] {
        if isBroodParasite { return [String(localized: "Lays its eggs in other birds' nests")] }
        if isMound { return [String(localized: "Buries its eggs in a mound that keeps them warm")] }
        var lines: [String] = []
        if !kinds.isEmpty { lines.append(kinds.map(\.title).formatted(.list(type: .or))) }
        if !sites.isEmpty {
            lines.append(String(localized: "Built \(sites.map(\.title).formatted(.list(type: .or)))"))
        }
        return lines
    }
}

enum HabitatOpenness: String, Sendable {
    case dense
    case semiOpen = "semi_open"
    case open

    var title: String {
        switch self {
        case .dense: String(localized: "Dense vegetation")
        case .semiOpen: String(localized: "Semi-open country")
        case .open: String(localized: "Open country")
        }
    }
}

enum HabitatMoisture: String, Sendable {
    case veryDry = "very dry"
    case dry
    case moderatelyHumid = "semi-humid"
    case humid
    case veryHumid = "very humid"

    var title: String {
        switch self {
        case .veryDry: String(localized: "Very dry")
        case .dry: String(localized: "Dry")
        case .moderatelyHumid: String(localized: "Moderately humid")
        case .humid: String(localized: "Humid")
        case .veryHumid: String(localized: "Very humid")
        }
    }
}

enum HabitatLight: String, Sendable {
    case open
    case semiOpen = "semi-open"
    case partlyShaded = "partly shaded"
    case shaded
    case dark

    var title: String {
        switch self {
        case .open: String(localized: "Open country")
        case .semiOpen: String(localized: "Semi-open country")
        case .partlyShaded: String(localized: "Partly shaded")
        case .shaded: String(localized: "Shaded")
        case .dark: String(localized: "Dark")
        }
    }
}

enum Danger: String, Sendable {
    case venomous, stings, bites, poisonous

    var title: String {
        switch self {
        case .venomous: String(localized: "Venomous")
        case .stings: String(localized: "Can sting")
        case .bites: String(localized: "Can bite or injure")
        case .poisonous: String(localized: "Poisonous to eat")
        }
    }
}

/// IUCN Red List category.
enum RedListStatus: String, Sendable {
    case leastConcern = "LC"
    case nearThreatened = "NT"
    case vulnerable = "VU"
    case endangered = "EN"
    case criticallyEndangered = "CR"
    case extinctInTheWild = "EW"
    case extinct = "EX"
    case dataDeficient = "DD"

    var title: String {
        switch self {
        case .leastConcern: String(localized: "Least Concern")
        case .nearThreatened: String(localized: "Near Threatened")
        case .vulnerable: String(localized: "Vulnerable")
        case .endangered: String(localized: "Endangered")
        case .criticallyEndangered: String(localized: "Critically Endangered")
        case .extinctInTheWild: String(localized: "Extinct in the Wild")
        case .extinct: String(localized: "Extinct")
        case .dataDeficient: String(localized: "Data Deficient")
        }
    }

    var color: Color {
        switch self {
        case .leastConcern: .green
        case .nearThreatened: Color(red: 0.6, green: 0.75, blue: 0.2)
        case .vulnerable: .yellow
        case .endangered: .orange
        case .criticallyEndangered: .red
        case .extinctInTheWild: .purple
        case .extinct: .black
        case .dataDeficient: .gray
        }
    }

    /// Vulnerable, endangered or critically endangered.
    var isThreatened: Bool { [.vulnerable, .endangered, .criticallyEndangered].contains(self) }
}
