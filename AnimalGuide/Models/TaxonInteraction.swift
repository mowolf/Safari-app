import Foundation

/// How two species are linked, from Global Biotic Interactions (`taxon_interaction`,
/// `DataPipeline/globi.py`). Each relation is stored from both sides.
enum InteractionRelation: String, CaseIterable, Sendable {
    case eats
    case visitsFlowers = "visits_flowers"
    case livesOn = "lives_on"
    case eatenBy = "eaten_by"
    case flowersVisitedBy = "flowers_visited_by"
    case hostOf = "host_of"

    /// "Eats", "Eaten By" …; fungi and plants grow on their hosts.
    func title(for kingdom: Kingdom) -> String {
        switch self {
        case .eats: String(localized: "Eats")
        case .visitsFlowers: String(localized: "Visits Flowers Of")
        case .livesOn: kingdom == .plants ? String(localized: "Grows On") : String(localized: "Lives On")
        case .eatenBy: String(localized: "Eaten By")
        case .flowersVisitedBy: String(localized: "Flowers Visited By")
        case .hostOf: String(localized: "Living On It")
        }
    }

    var symbol: String {
        switch self {
        case .eats: "fork.knife"
        case .visitsFlowers: "camera.macro"
        case .livesOn: "leaf"
        case .eatenBy: "exclamationmark.triangle"
        case .flowersVisitedBy: "ladybug"
        case .hostOf: "ant"
        }
    }
}

/// One partner of a species: an animal, plant or fungus in either catalog.
struct TaxonInteraction: Hashable, Sendable, Identifiable {
    let relation: InteractionRelation
    let partnerID: Int
    let partnerKingdom: Kingdom
    /// GloBI records of this pair; partners with more come first.
    let records: Int

    var id: String { "\(relation.rawValue):\(partnerID)" }
}
