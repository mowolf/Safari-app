import SwiftUI

/// Whether a species lives in a region on its own or was brought there by people
/// (`region_taxon.introduced`): plants from the WCVP distributions
/// (`DataPipeline/plant_native_status.py`), introduced and invasive species of both kingdoms
/// from GRIIS (`DataPipeline/griis.py`). Animals have no native records, only introduced ones.
enum NativeStatus: Int, Hashable, Sendable {
    case native = 0
    case introduced = 1
    /// Introduced and spreading with harm to nature or people.
    case invasive = 2

    var isIntroduced: Bool { self != .native }

    /// Several regions: native in one of them wins, otherwise the stronger status.
    static func merged(_ first: NativeStatus?, _ second: NativeStatus?) -> NativeStatus? {
        if first == .native || second == .native { return .native }
        guard let first, let second else { return first ?? second }
        return first.rawValue >= second.rawValue ? first : second
    }
}

/// The months an animal is seen, relative to its group (`taxon_season`,
/// `DataPipeline/animal_seasons.py`): summer visitors and butterflies have a season,
/// residents are seen all year.
struct AnimalSeason: Hashable, Sendable {
    /// Per month, January first, scaled to the peak month (0–9).
    var months: [Int]
    var southernHemisphere: Bool
}

/// Seasons, mushroom features and uses of a plant or fungus, from `plant_trait`
/// (`DataPipeline/plant_traits.py` and the scripts that fill it). Every field is optional.
struct PlantTraits: Hashable, Sendable {
    /// Observations per month, January first, scaled to the peak month (0–9).
    var flowering: [Int]?
    /// Fruits or seeds; for fungi the months their fruiting bodies are seen.
    var fruiting: [Int]?
    /// Where the months were counted.
    var southernHemisphere = false

    // Wikipedia mycomorphbox (fungi)
    var hymenium: [Hymenium] = []
    var capShapes: [CapShape] = []
    var attachment: [GillAttachment] = []
    var stipe: [StipeFeature] = []
    var sporePrint: [SporePrintColor] = []
    var ecology: [FungusEcology] = []
    var edibility: [Edibility] = []

    /// What people use it for (Wikidata).
    var uses: [PlantUse] = []

    // USDA PLANTS characteristics (North American plants)
    var flowerColor: PlantColor?
    var fruitColor: PlantColor?
    /// Mature height in metres.
    var heightMeters: Double?
    var toxicity: PlantToxicity?
    /// true: keeps its leaves over winter; false: loses them.
    var evergreen: Bool?
    var sources: [String] = []

    var hasMushroomFeatures: Bool {
        !(hymenium.isEmpty && capShapes.isEmpty && attachment.isEmpty && stipe.isEmpty && sporePrint.isEmpty)
    }

    var isEmpty: Bool {
        flowering == nil && fruiting == nil && !hasMushroomFeatures && ecology.isEmpty && edibility.isEmpty
            && uses.isEmpty && !hasUSDAFacts
    }

    var hasUSDAFacts: Bool {
        flowerColor != nil || fruitColor != nil || heightMeters != nil || evergreen != nil
            || (toxicity.map { $0 != .none } ?? false)
    }

    /// "000136984100" → [0, 0, 0, 1, 3, …]; nil unless 12 digits.
    static func months(_ text: String?) -> [Int]? {
        guard let text, text.count == 12 else { return nil }
        let values = text.compactMap { $0.wholeNumberValue }
        return values.count == 12 ? values : nil
    }

    /// The main months of a season ("Apr–Jun", "Mar–May, Sep"), from months at a third of
    /// the peak or more; runs may wrap around the new year ("Nov–Feb").
    static func seasonText(_ months: [Int]) -> String? {
        let active = months.map { $0 >= 3 }
        guard active.contains(true) else { return nil }
        if !active.contains(false) { return String(localized: "All year") }
        let symbols = Calendar.current.shortStandaloneMonthSymbols
        // Start after an inactive month so a run across December–January stays whole.
        let start = (active.lastIndex(of: false)! + 1) % 12
        var runs: [(Int, Int)] = []
        var runStart: Int?
        for step in 0...12 {
            let month = (start + step) % 12
            let isActive = step < 12 && active[month]
            if isActive, runStart == nil { runStart = month }
            if !isActive, let first = runStart {
                runs.append((first, (month + 11) % 12))
                runStart = nil
            }
        }
        return runs.map { first, last in
            first == last ? symbols[first] : "\(symbols[first])–\(symbols[last])"
        }.formatted(.list(type: .and))
    }
}

enum Hymenium: String, CaseIterable, Sendable {
    case gills, pores, teeth, ridges, smooth, gleba

    var title: String {
        switch self {
        case .gills: String(localized: "Gills")
        case .pores: String(localized: "Pores")
        case .teeth: String(localized: "Teeth or spines")
        case .ridges: String(localized: "Ridges")
        case .smooth: String(localized: "Smooth underside")
        case .gleba: String(localized: "Spores inside (gleba)")
        }
    }
}

enum CapShape: String, CaseIterable, Sendable {
    case campanulate, conical, convex, depressed, flat, infundibuliform, offset, ovate, umbilicate, umbonate, none

    var title: String {
        switch self {
        case .campanulate: String(localized: "Bell-shaped")
        case .conical: String(localized: "Conical")
        case .convex: String(localized: "Convex")
        case .depressed: String(localized: "Depressed")
        case .flat: String(localized: "Flat")
        case .infundibuliform: String(localized: "Funnel-shaped")
        case .offset: String(localized: "Offset (stem at the side)")
        case .ovate: String(localized: "Egg-shaped")
        case .umbilicate: String(localized: "Navel-shaped")
        case .umbonate: String(localized: "With a central bump")
        case .none: String(localized: "No distinct cap")
        }
    }
}

enum GillAttachment: String, CaseIterable, Sendable {
    case free, adnate, adnexed, decurrent, subdecurrent, emarginate, sinuate, seceding

    var title: String {
        switch self {
        case .free: String(localized: "Free from the stem")
        case .adnate: String(localized: "Broadly attached")
        case .adnexed: String(localized: "Narrowly attached")
        case .decurrent: String(localized: "Running down the stem")
        case .subdecurrent: String(localized: "Running slightly down the stem")
        case .emarginate, .sinuate: String(localized: "Notched at the stem")
        case .seceding: String(localized: "Pulling away from the stem")
        }
    }
}

enum StipeFeature: String, CaseIterable, Sendable {
    case ring, volva, cortina, bare, none

    var title: String {
        switch self {
        case .ring: String(localized: "Ring")
        case .volva: String(localized: "Volva (cup at the base)")
        case .cortina: String(localized: "Cobweb veil")
        case .bare: String(localized: "Bare stem")
        case .none: String(localized: "No stem")
        }
    }
}

enum SporePrintColor: String, CaseIterable, Sendable {
    case white, cream, buff, yellow, ochre, tan, salmon, pink, green, olive, brown, purple, black
    case oliveBrown = "olive-brown", blackishBrown = "blackish-brown", reddishBrown = "reddish-brown"
    case pinkishBrown = "pinkish-brown", yellowOrange = "yellow-orange", purpleBlack = "purple-black"
    case purpleBrown = "purple-brown", yellowBrown = "yellow-brown"

    var title: String {
        switch self {
        case .white: String(localized: "White")
        case .cream: String(localized: "Cream")
        case .buff: String(localized: "Buff")
        case .yellow: String(localized: "Yellow")
        case .ochre: String(localized: "Ochre")
        case .tan: String(localized: "Tan")
        case .salmon: String(localized: "Salmon")
        case .pink: String(localized: "Pink")
        case .green: String(localized: "Green")
        case .olive: String(localized: "Olive")
        case .brown: String(localized: "Brown")
        case .purple: String(localized: "Purple")
        case .black: String(localized: "Black")
        case .oliveBrown: String(localized: "Olive-brown")
        case .blackishBrown: String(localized: "Blackish brown")
        case .reddishBrown: String(localized: "Reddish brown")
        case .pinkishBrown: String(localized: "Pinkish brown")
        case .yellowOrange: String(localized: "Yellow-orange")
        case .purpleBlack: String(localized: "Purple-black")
        case .purpleBrown: String(localized: "Purple-brown")
        case .yellowBrown: String(localized: "Yellow-brown")
        }
    }

    /// The template's own swatch colours.
    var swatch: Color {
        let hex: UInt32 = switch self {
        case .black: 0x000000
        case .white: 0xFFFFFF
        case .olive: 0x788861
        case .oliveBrown: 0x878156
        case .brown: 0x5D431F
        case .yellow: 0xF2EFBA
        case .pink: 0xF7CFCA
        case .tan: 0xCBA777
        case .salmon: 0xF6CFB3
        case .ochre: 0xCC7722
        case .cream: 0xFAF5E7
        case .buff: 0xEBD69A
        case .blackishBrown: 0x271C13
        case .reddishBrown: 0x67321A
        case .pinkishBrown: 0xF4C6A6
        case .green: 0x7C8A68
        case .yellowOrange: 0xFFBF68
        case .purple: 0x5A4364
        case .purpleBlack: 0x3B2A42
        case .purpleBrown: 0x4B3545
        case .yellowBrown: 0xCB9735
        }
        return Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                     blue: Double(hex & 0xFF) / 255)
    }
}

enum FungusEcology: String, CaseIterable, Sendable {
    case mycorrhizal, saprotrophic, parasitic

    var title: String {
        switch self {
        case .mycorrhizal: String(localized: "Mycorrhizal (lives with tree roots)")
        case .saprotrophic: String(localized: "Saprotrophic (feeds on dead matter)")
        case .parasitic: String(localized: "Parasitic")
        }
    }
}

/// The mycomorphbox's edibility values. Shown as information only, never as advice to eat.
/// Flower and fruit colours as USDA PLANTS names them.
enum PlantColor: String, CaseIterable, Sendable {
    case white, yellow, orange, red, pink, purple, blue, green, brown, black, gray

    init?(usda: String?) {
        guard let usda else { return nil }
        self.init(rawValue: usda == "grey" ? "gray" : usda)
    }

    var title: String {
        switch self {
        case .white: String(localized: "White")
        case .yellow: String(localized: "Yellow")
        case .orange: String(localized: "Orange")
        case .red: String(localized: "Red")
        case .pink: String(localized: "Pink")
        case .purple: String(localized: "Purple")
        case .blue: String(localized: "Blue")
        case .green: String(localized: "Green")
        case .brown: String(localized: "Brown")
        case .black: String(localized: "Black")
        case .gray: String(localized: "Gray")
        }
    }

    var swatch: Color {
        switch self {
        case .white: .white
        case .yellow: .yellow
        case .orange: .orange
        case .red: .red
        case .pink: .pink
        case .purple: .purple
        case .blue: .blue
        case .green: .green
        case .brown: .brown
        case .black: .black
        case .gray: .gray
        }
    }
}

/// USDA PLANTS toxicity to people or livestock.
enum PlantToxicity: String, CaseIterable, Sendable {
    case none, slight, moderate, severe

    var title: String {
        switch self {
        case .none: String(localized: "Not toxic")
        case .slight: String(localized: "Slightly toxic")
        case .moderate: String(localized: "Moderately toxic")
        case .severe: String(localized: "Highly toxic")
        }
    }

    var color: Color {
        switch self {
        case .severe: .red
        case .moderate: .orange
        default: .primary
        }
    }
}

enum Edibility: String, CaseIterable, Sendable {
    case choice, edible, unpalatable, inedible, caution, allergenic, unknown, psychoactive, poisonous, deadly

    var title: String {
        switch self {
        case .choice: String(localized: "Choice edible")
        case .edible: String(localized: "Edible")
        case .unpalatable: String(localized: "Edible but unpalatable")
        case .inedible: String(localized: "Inedible")
        case .caution: String(localized: "Not recommended")
        case .allergenic: String(localized: "Can cause allergic reactions")
        case .unknown: String(localized: "Unknown edibility")
        case .psychoactive: String(localized: "Psychoactive")
        case .poisonous: String(localized: "Poisonous")
        case .deadly: String(localized: "Deadly poisonous")
        }
    }

    var isDangerous: Bool {
        self == .poisonous || self == .deadly || self == .psychoactive || self == .allergenic
    }

    var color: Color {
        switch self {
        case .deadly: .red
        case .poisonous, .psychoactive, .allergenic: .orange
        default: .primary
        }
    }
}

/// What people use a plant or fungus for, from Wikidata's products of the taxon.
enum PlantUse: String, CaseIterable, Sendable {
    case fruit, vegetable, nut, grain, legume, spice, herb, beverage, oil, sweetener, mushroom
    case medicine, wood, fibre, dye, resin

    var title: String {
        switch self {
        case .fruit: String(localized: "Fruit")
        case .vegetable: String(localized: "Vegetable")
        case .nut: String(localized: "Nuts")
        case .grain: String(localized: "Grain")
        case .legume: String(localized: "Pulses")
        case .spice: String(localized: "Spice")
        case .herb: String(localized: "Herb")
        case .beverage: String(localized: "Drinks")
        case .oil: String(localized: "Oil")
        case .sweetener: String(localized: "Sugar or sweetener")
        case .mushroom: String(localized: "Edible mushroom")
        case .medicine: String(localized: "Medicine")
        case .wood: String(localized: "Wood")
        case .fibre: String(localized: "Fibre")
        case .dye: String(localized: "Dye")
        case .resin: String(localized: "Resin or rubber")
        }
    }

    var isFood: Bool {
        switch self {
        case .medicine, .wood, .fibre, .dye, .resin: false
        default: true
        }
    }
}
