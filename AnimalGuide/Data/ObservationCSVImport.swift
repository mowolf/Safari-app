import Foundation

extension ObservationCSV {
    /// Matches known IDs and exact scientific names. Ambiguous or absent names stay in My List
    /// as unidentified sightings, with the source's suggested name available in the notes.
    @MainActor
    func archive(using library: AnimalLibrary, skipping assignedIDs: Set<UUID>) async throws -> LifeListArchive {
        struct Lookup: Hashable {
            let id: Int?
            let name: String?
        }

        var archive = LifeListArchive(records: [])
        var entries: [Int: LifeListArchive.Entry] = [:]
        var drafts: [LifeListArchive.SightingEntry] = []
        var resolved: [Lookup: Animal?] = [:]
        var seen = assignedIDs

        for observation in observations where seen.insert(observation.id).inserted {
            try Task.checkCancellation()
            let lookup = Lookup(id: observation.taxonID, name: observation.scientificName)
            let animal: Animal?
            if let cached = resolved[lookup] {
                animal = cached
            } else {
                var match: Animal?
                if let id = lookup.id { match = try await library.animal(id: id) }
                if match == nil, let name = lookup.name {
                    let matches = try await library.searchAnimals(named: name)
                        .filter { $0.scientificName.caseInsensitiveCompare(name) == .orderedSame }
                    if matches.count == 1 { match = matches[0] }
                }
                resolved.updateValue(match, forKey: lookup)
                animal = match
            }

            let notes: String?
            if animal == nil, let label = observation.label {
                let source = String(localized: "Imported identification: \(label)")
                notes = [source, observation.notes].compactMap { $0 }.joined(separator: "\n")
            } else {
                notes = observation.notes
            }
            let addedAt = observation.date ?? .now
            let item = LifeListArchive.SightingEntry(
                backupID: observation.id, date: observation.date,
                minuteOfDay: observation.minuteOfDay, countryCode: observation.country,
                location: observation.place, latitude: observation.latitude, longitude: observation.longitude,
                createdAt: addedAt, notes: notes
            )
            if let animal {
                var entry = entries[animal.id] ?? LifeListArchive.Entry(
                    taxonID: animal.id, scientificName: animal.scientificName, commonName: animal.commonName,
                    group: animal.group.rawValue, seenAt: addedAt, sightings: []
                )
                entry.seenAt = min(entry.seenAt, addedAt)
                entry.sightings.append(item)
                entries[animal.id] = entry
            } else {
                drafts.append(item)
            }
        }
        archive.animals = Array(entries.values)
        archive.unidentifiedSightings = drafts
        return archive
    }
}
