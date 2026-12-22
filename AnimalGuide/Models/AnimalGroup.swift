import SwiftUI

/// The two catalogs the app ships: animals, and plants with fungi. They share every screen,
/// but each has its own data files, groups and life list.
enum Kingdom: String, CaseIterable, Identifiable, Sendable {
    case animals
    case plants

    static let storageKey = "kingdom"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .animals: String(localized: "Animals")
        case .plants: String(localized: "Plants & Fungi")
        }
    }

    var symbol: String {
        switch self {
        case .animals: "pawprint.fill"
        case .plants: "leaf.fill"
        }
    }

    /// The catalog's resource files in the app bundle.
    var catalogResource: String { self == .animals ? "AnimalGuide" : "PlantGuide" }
    var rangesResource: String { self == .animals ? "AnimalRanges" : "PlantRanges" }
    var companionResources: [String] {
        self == .animals ? ["AnimalNames", "AnimalSounds", "AnimalFoodWeb"] : ["PlantNames", "PlantFoodWeb"]
    }
    var notesResource: String? { self == .animals ? "AnimalNotes" : nil }

    var groups: [AnimalGroup] { AnimalGroup.allCases.filter { $0.kingdom == self } }

    /// The UI text for this side: `animals` as written, `plants` on the plant side.
    func key(_ animals: LocalizedStringKey, _ plants: LocalizedStringKey) -> LocalizedStringKey {
        self == .animals ? animals : plants
    }

    func string(_ animals: String.LocalizationValue, _ plants: String.LocalizationValue) -> String {
        self == .animals ? String(localized: animals) : String(localized: plants)
    }
}

/// The Animals | Plants & Fungi switch at the top of Explore and the Life List.
struct KingdomPicker: View {
    @AppStorage(Kingdom.storageKey) private var kingdom = Kingdom.animals

    var body: some View {
        Picker("Show", selection: $kingdom) {
            ForEach(Kingdom.allCases) { kingdom in
                Text(kingdom.title).tag(kingdom)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .id(ScrollTop.id) // the first row of Explore and the Life List: where re-tapping the tab scrolls to
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }
}

extension EnvironmentValues {
    /// Which catalog the screens show (Explore and the Life List switch it).
    @Entry var kingdom: Kingdom = .animals
    /// Both catalogs, for screens that search animals and plants together (photo identification).
    @Entry var catalogLibraries: [Kingdom: AnimalLibrary] = [:]
}

/// The broad groups, matching the collections of the iNaturalist open range maps
/// (`iconic_group` in the database); for plants and fungi the pipeline's own six groups.
enum AnimalGroup: String, CaseIterable, Identifiable, Sendable, Codable {
    case mammals = "Mammalia"
    case birds = "Aves"
    case reptiles = "Reptilia"
    case amphibians = "Amphibia"
    case fish = "Actinopterygii"
    case insects = "Insecta"
    case arachnids = "Arachnida"
    case molluscs = "Mollusca"
    case other = "OtherAnimalia"
    case floweringPlants = "FloweringPlants"
    case conifers = "Conifers"
    case ferns = "Ferns"
    case mosses = "Mosses"
    case fungi = "Fungi"
    case lichens = "Lichens"

    var id: String { rawValue }

    init(iconicGroup: String) {
        self = AnimalGroup(rawValue: iconicGroup) ?? .other
    }

    var kingdom: Kingdom {
        switch self {
        case .floweringPlants, .conifers, .ferns, .mosses, .fungi, .lichens: .plants
        default: .animals
        }
    }

    var title: String {
        switch self {
        case .mammals: String(localized: "Mammals")
        case .birds: String(localized: "Birds")
        case .reptiles: String(localized: "Reptiles")
        case .amphibians: String(localized: "Amphibians")
        case .fish: String(localized: "Fish")
        case .insects: String(localized: "Insects")
        case .arachnids: String(localized: "Arachnids")
        case .molluscs: String(localized: "Molluscs")
        case .other: String(localized: "Other Animals")
        case .floweringPlants: String(localized: "Flowering Plants")
        case .conifers: String(localized: "Conifers")
        case .ferns: String(localized: "Ferns")
        case .mosses: String(localized: "Mosses")
        case .fungi: String(localized: "Fungi")
        case .lichens: String(localized: "Lichens")
        }
    }

    var symbol: String {
        switch self {
        case .mammals: "pawprint.fill"
        case .birds: "bird.fill"
        case .reptiles: "lizard.fill"
        case .amphibians: "drop.fill"
        case .fish: "fish.fill"
        case .insects: "ladybug.fill"
        case .arachnids: "circle.hexagongrid.fill"
        case .molluscs: "hurricane"
        case .other: "sparkles"
        case .floweringPlants: "camera.macro"
        case .conifers: "tree.fill"
        case .ferns: "leaf.fill"
        case .mosses: "laurel.leading"
        case .fungi: "umbrella.fill"
        case .lichens: "allergens"
        }
    }

    var color: Color {
        switch self {
        case .mammals: .brown
        case .birds: .blue
        case .reptiles: .green
        case .amphibians: .teal
        case .fish: .cyan
        case .insects: .orange
        case .arachnids: .purple
        case .molluscs: .pink
        case .other: .gray
        case .floweringPlants: .pink
        case .conifers: .green
        case .ferns: .mint
        case .mosses: .teal
        case .fungi: .brown
        case .lichens: .yellow
        }
    }
}
