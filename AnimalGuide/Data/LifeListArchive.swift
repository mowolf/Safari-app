import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The life list as a portable JSON file, for backups and moving to another device.
struct LifeListArchive: Codable, Sendable {
    static let formatName = "animal-guide-life-list"
    static let currentVersion = 1

    struct Entry: Codable, Sendable {
        var taxonID: Int
        var scientificName: String
        var commonName: String?
        var group: String
        var seenAt: Date
        var sightings: [SightingEntry]
    }

    struct SightingEntry: Codable, Sendable {
        var date: Date?
        var countryCode: String?
        var location: String?
        var latitude: Double?
        var longitude: Double?
        var createdAt: Date?
        var notes: String?
    }

    /// A tag with its animals (added in later exports; older files have none).
    struct TagEntry: Codable, Sendable {
        var name: String
        var symbol: String
        var color: String
        var isWishlist: Bool
        var createdAt: Date
        var animals: [TaggedAnimal]
    }

    struct TaggedAnimal: Codable, Sendable {
        var taxonID: Int
        var scientificName: String
        var commonName: String?
        var group: String
        var addedAt: Date
    }

    var format = LifeListArchive.formatName
    var version = LifeListArchive.currentVersion
    var exportedAt = Date.now
    var animals: [Entry]
    var tags: [TagEntry]?

    init(records: [SeenAnimal], tags: [AnimalTag] = []) {
        animals = records
            .sorted { $0.seenAt < $1.seenAt }
            .map { record in
                Entry(taxonID: record.taxonID,
                      scientificName: record.scientificName,
                      commonName: record.commonName,
                      group: record.groupRawValue,
                      seenAt: record.seenAt,
                      sightings: record.sortedSightings.map { sighting in
                          SightingEntry(date: sighting.date,
                                        countryCode: sighting.countryCode,
                                        location: sighting.location,
                                        latitude: sighting.latitude,
                                        longitude: sighting.longitude,
                                        createdAt: sighting.createdAt,
                                        notes: sighting.notes)
                      })
            }
        self.tags = tags.sorted { $0.createdAt < $1.createdAt }.map { tag in
            TagEntry(name: tag.name, symbol: tag.symbol, color: tag.colorName, isWishlist: tag.isWishlist,
                     createdAt: tag.createdAt,
                     animals: tag.sortedMemberships.reversed().map { member in
                         TaggedAnimal(taxonID: member.taxonID, scientificName: member.scientificName,
                                      commonName: member.commonName, group: member.groupRawValue,
                                      addedAt: member.addedAt)
                     })
        }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> LifeListArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let archive = try? decoder.decode(LifeListArchive.self, from: data),
              archive.format == formatName else {
            throw ImportError.notALifeList
        }
        guard archive.version <= currentVersion else { throw ImportError.newerVersion }
        return archive
    }

    enum ImportError: LocalizedError {
        case notALifeList
        case newerVersion

        var errorDescription: String? {
            switch self {
            case .notALifeList: String(localized: "This file is not an Animal Guide life list.")
            case .newerVersion: String(localized: "This life list was exported by a newer version of Animal Guide.")
            }
        }
    }

    struct ImportResult {
        var newAnimals = 0
        var newSightings = 0
        var newTaggedAnimals = 0
    }
}

/// Wraps already encoded archive data for `fileExporter`.
struct LifeListDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

extension ModelContext {
    /// Merges an archive into the life list. Animals already on the list keep
    /// their record; only sightings that are not there yet are added.
    func importLifeList(_ archive: LifeListArchive) throws -> LifeListArchive.ImportResult {
        var result = LifeListArchive.ImportResult()
        let existing = try fetch(FetchDescriptor<SeenAnimal>())
        var byTaxon = Dictionary(existing.map { ($0.taxonID, $0) }, uniquingKeysWith: { first, _ in first })

        for entry in archive.animals {
            let record: SeenAnimal
            if let found = byTaxon[entry.taxonID] {
                record = found
                // Keep the earliest "added" date across devices.
                if entry.seenAt < record.seenAt { record.seenAt = entry.seenAt }
            } else {
                record = SeenAnimal(taxonID: entry.taxonID, scientificName: entry.scientificName,
                                    commonName: entry.commonName, groupRawValue: entry.group,
                                    seenAt: entry.seenAt)
                insert(record)
                byTaxon[entry.taxonID] = record
                result.newAnimals += 1
            }

            var known = Set(record.allSightings.map(Self.sightingKey))
            for item in entry.sightings {
                let sighting = Sighting(date: item.date, countryCode: item.countryCode, location: item.location,
                                        latitude: item.latitude, longitude: item.longitude)
                if let createdAt = item.createdAt { sighting.createdAt = createdAt }
                sighting.notes = item.notes
                let key = Self.sightingKey(sighting)
                guard !known.contains(key) else { continue }
                known.insert(key)
                insert(sighting)
                sighting.animal = record
                result.newSightings += 1
            }
        }
        result.newTaggedAnimals = try importTags(archive.tags ?? [])
        try save()
        return result
    }

    /// Adds the archive's tags: matched to existing tags by name (the wishlist to the
    /// wishlist), and only animals not in the tag yet are added. Returns how many were added.
    private func importTags(_ entries: [LifeListArchive.TagEntry]) throws -> Int {
        var added = 0
        let existing = try fetch(FetchDescriptor<AnimalTag>(sortBy: [SortDescriptor(\.createdAt)]))
        for entry in entries {
            let tag: AnimalTag
            if let match = existing.first(where: { entry.isWishlist ? $0.isWishlist
                                                     : (!$0.isWishlist && $0.name == entry.name) }) {
                tag = match
            } else {
                tag = AnimalTag(name: entry.name, symbol: entry.symbol,
                                color: TagColor(rawValue: entry.color) ?? .blue, isWishlist: entry.isWishlist)
                tag.createdAt = entry.createdAt
                insert(tag)
            }
            var known = tag.taxonIDs
            for animal in entry.animals where known.insert(animal.taxonID).inserted {
                let membership = TagMembership(taxonID: animal.taxonID, scientificName: animal.scientificName,
                                               commonName: animal.commonName, groupRawValue: animal.group,
                                               addedAt: animal.addedAt)
                insert(membership)
                membership.tag = tag
                added += 1
            }
        }
        return added
    }

    /// Identifies a sighting for de-duplication when the same file is imported twice.
    private static func sightingKey(_ sighting: Sighting) -> String {
        let date = sighting.date.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "-"
        let lat = sighting.latitude.map { String(format: "%.5f", $0) } ?? "-"
        let lon = sighting.longitude.map { String(format: "%.5f", $0) } ?? "-"
        return [date, sighting.countryCode ?? "-", sighting.location ?? "-", lat, lon].joined(separator: "|")
    }
}
