import SwiftUI

/// The broad animal groups, matching the collections of the iNaturalist
/// open range maps (`iconic_group` in the database).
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

    var id: String { rawValue }

    init(iconicGroup: String) {
        self = AnimalGroup(rawValue: iconicGroup) ?? .other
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
        }
    }
}
