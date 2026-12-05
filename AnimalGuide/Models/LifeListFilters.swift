import CoreLocation
import Foundation
import SwiftData

struct LifeListFilters: Equatable {
    var location = SavedSightingFilter()
    var group: AnimalGroup?
    var className: String?
    var order: String?
    var family: String?
    var traits = BrowseTraitFilters()
    var tagID: PersistentIdentifier?

    var isEmpty: Bool { self == LifeListFilters() }

    mutating func selectGroup(_ value: AnimalGroup?) {
        group = value
        selectClass(nil)
    }

    mutating func selectClass(_ value: String?) {
        className = value
        selectOrder(nil)
    }

    mutating func selectOrder(_ value: String?) {
        order = value
        family = nil
    }

    func matches(_ item: LifeListFilterItem) -> Bool {
        let taxonomy = item.taxonomy
        return (group == nil || group == taxonomy.group)
            && (className == nil || className == taxonomy.className)
            && (order == nil || order == taxonomy.order)
            && (family == nil || family == taxonomy.family)
            && tagID.map { item.tagIDs.contains($0) } != false
            && traits.matches(group: taxonomy.group, traits: item.traits)
            && (location.isEmpty || item.record.allSightings.contains(where: location.matches))
    }
}

struct LifeListFilterItem {
    let record: SeenAnimal
    let taxonomy: AnimalTaxonomy
    let traits: AnimalTraits?
    let tagIDs: Set<PersistentIdentifier>
}

struct SavedSightingFilter: Equatable {
    var country: String?
    var point: GeoPoint?

    var isEmpty: Bool { country == nil && point == nil }

    func matches(_ sighting: Sighting) -> Bool {
        if let country, Self.countryCode(of: sighting) != country { return false }
        guard let point else { return true }
        guard let pin = sighting.point else { return false }
        let target = CLLocation(latitude: point.latitude, longitude: point.longitude)
        let saved = CLLocation(latitude: pin.latitude, longitude: pin.longitude)
        let distance = target.distance(from: saved)
        return (0...30_000).contains(distance)
    }

    static func countryCode(of sighting: Sighting) -> String? {
        guard let code = sighting.countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !code.isEmpty else { return nil }
        return code
    }

    static func countryName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
}
