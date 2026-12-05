import Foundation
import SwiftData

struct LifeListFilters: Equatable {
    var location = LifeListRangeFilter()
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

    func matches(_ item: LifeListFilterItem, catalog: LifeListFilterCatalog?,
                 pinnedRange: LifeListRangeResult?) -> Bool {
        let id = item.record.taxonID
        let taxonomy = catalog?.taxonomy(for: item.record) ?? AnimalTaxonomy(group: item.record.group)
        return (group == nil || group == taxonomy.group)
            && (className == nil || className == taxonomy.className)
            && (order == nil || order == taxonomy.order)
            && (family == nil || family == taxonomy.family)
            && tagID.map { item.tagIDs.contains($0) } != false
            && traits.matches(group: taxonomy.group, traits: catalog?.traitsByID[id])
            && location.matches(taxonID: id, countries: catalog?.countriesByID[id] ?? [], pinnedRange: pinnedRange)
    }
}

struct LifeListFilterItem {
    let record: SeenAnimal
    let tagIDs: Set<PersistentIdentifier>
}

/// Shared by the list and its filter sheet, including while the catalog is still loading.
struct LifeListFilterCatalog {
    let taxonomyByID: [Int: AnimalTaxonomy]
    let traitsByID: [Int: AnimalTraits]
    let countriesByID: [Int: Set<String>]

    func taxonomy(for record: SeenAnimal) -> AnimalTaxonomy {
        taxonomyByID[record.taxonID] ?? AnimalTaxonomy(group: record.group)
    }
}

struct LifeListRangeFilter: Equatable {
    var country: String?
    var point: GeoPoint?

    func matches(taxonID: Int, countries: Set<String>, pinnedRange: LifeListRangeResult?) -> Bool {
        if let country, !countries.contains(country) { return false }
        guard let point else { return true }
        return pinnedRange?.point == point && pinnedRange?.taxonIDs?.contains(taxonID) == true
    }
}

/// The result of the offline point lookup. Nil IDs indicate a lookup failure.
struct LifeListRangeResult {
    let point: GeoPoint
    let taxonIDs: Set<Int>?
}
