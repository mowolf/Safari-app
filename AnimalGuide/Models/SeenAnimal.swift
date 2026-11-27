import Foundation
import SwiftData

/// An entry on the user's lifetime list. There is exactly one record per
/// taxon: an animal is either seen or not, no individual sightings are kept.
@Model
final class SeenAnimal {
    @Attribute(.unique) var taxonID: Int
    var scientificName: String
    var commonName: String?
    var groupRawValue: String
    var seenAt: Date

    init(animal: Animal, seenAt: Date = .now) {
        self.taxonID = animal.id
        self.scientificName = animal.scientificName
        self.commonName = animal.commonName
        self.groupRawValue = animal.group.rawValue
        self.seenAt = seenAt
    }

    var group: AnimalGroup { AnimalGroup(iconicGroup: groupRawValue) }
    var displayName: String { commonName ?? scientificName }
}

extension ModelContext {
    /// Adds the animal to the life list, or removes it if it is already there.
    func toggleSeen(_ animal: Animal) {
        let id = animal.id
        let descriptor = FetchDescriptor<SeenAnimal>(predicate: #Predicate { $0.taxonID == id })
        if let existing = try? fetch(descriptor), !existing.isEmpty {
            for record in existing { delete(record) }
        } else {
            insert(SeenAnimal(animal: animal))
        }
        try? save()
    }
}
