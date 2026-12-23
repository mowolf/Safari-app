import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The life list as a portable JSON file, for backups and moving to another device.
struct LifeListArchive: Codable, Sendable {
    static let formatName = "animal-guide-life-list"
    static let currentVersion = 3

    struct Entry: Codable, Sendable {
        var taxonID: Int
        var scientificName: String
        var commonName: String?
        var group: String
        var seenAt: Date
        var sightings: [SightingEntry]
    }

    struct SightingEntry: Codable, Sendable {
        var backupID: UUID?
        var date: Date?
        /// Added in later exports.
        var minuteOfDay: Int?
        var countryCode: String?
        var location: String?
        var latitude: Double?
        var longitude: Double?
        var createdAt: Date?
        var notes: String?
        var photos: [PhotoEntry]?

        init(backupID: UUID, date: Date?, minuteOfDay: Int? = nil, countryCode: String?, location: String?, latitude: Double?,
             longitude: Double?, createdAt: Date, notes: String?) {
            self.backupID = backupID
            self.date = date
            self.minuteOfDay = minuteOfDay
            self.countryCode = countryCode
            self.location = location
            self.latitude = latitude
            self.longitude = longitude
            self.createdAt = createdAt
            self.notes = notes
            photos = nil
        }

        init(_ sighting: Sighting) {
            backupID = sighting.backupID
            date = sighting.date
            minuteOfDay = sighting.minuteOfDay
            countryCode = sighting.countryCode
            location = sighting.location
            latitude = sighting.latitude
            longitude = sighting.longitude
            createdAt = sighting.createdAt
            notes = sighting.notes
            photos = sighting.sortedPhotos.map {
                PhotoEntry(imageData: $0.imageData, thumbnailData: $0.thumbnailData, createdAt: $0.createdAt)
            }
        }

        func restore() -> Sighting {
            let sighting = Sighting(date: date, countryCode: countryCode, location: location,
                                    latitude: latitude, longitude: longitude)
            sighting.backupID = backupID
            if Sighting.savesTime { sighting.minuteOfDay = minuteOfDay }
            if let createdAt { sighting.createdAt = createdAt }
            sighting.notes = notes
            return sighting
        }
    }

    struct PhotoEntry: Codable, Sendable {
        var imageData: Data?
        var thumbnailData: Data?
        var createdAt: Date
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
    var unidentifiedSightings: [SightingEntry]?

    init(records: [SeenAnimal], tags: [AnimalTag] = [], unidentified: [Sighting] = []) {
        animals = records
            .sorted { $0.seenAt < $1.seenAt }
            .map { record in
                Entry(taxonID: record.taxonID,
                      scientificName: record.scientificName,
                      commonName: record.commonName,
                      group: record.groupRawValue,
                      seenAt: record.seenAt,
                      sightings: record.sortedSightings.map(SightingEntry.init))
            }
        unidentifiedSightings = unidentified.sorted { $0.createdAt < $1.createdAt }.map(SightingEntry.init)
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
        var saved = false
        defer { if !saved { rollback() } }
        var result = LifeListArchive.ImportResult()
        let existing = try fetch(FetchDescriptor<SeenAnimal>())
        var byTaxon = Dictionary(existing.map { ($0.taxonID, $0) }, uniquingKeysWith: { first, _ in first })
        let drafts = try fetch(FetchDescriptor<Sighting>(predicate: #Predicate { $0.needsIdentification }))
        var draftsByID = Dictionary(drafts.compactMap { sighting in sighting.backupID.map { ($0, sighting) } },
                                    uniquingKeysWith: { first, _ in first })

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

            result.newSightings += importSightings(entry.sightings, for: record, draftsByID: &draftsByID)
        }
        let identifiedByID = Dictionary(byTaxon.values.flatMap(\.allSightings).compactMap { sighting in
            sighting.backupID.map { ($0, sighting) }
        }, uniquingKeysWith: { first, _ in first })
        for item in archive.unidentifiedSightings ?? [] {
            let target: Sighting
            if let id = item.backupID, let existing = identifiedByID[id] ?? draftsByID[id] {
                target = existing
            } else {
                target = item.restore()
                if target.backupID == nil { target.backupID = UUID() }
                target.needsIdentification = true
                insert(target)
                if let id = target.backupID { draftsByID[id] = target }
                result.newSightings += 1
            }
            importPhotos(item.photos ?? [], for: target)
        }
        result.newTaggedAnimals = try importTags(archive.tags ?? [])
        try save()
        saved = true
        return result
    }

    private func importSightings(_ entries: [LifeListArchive.SightingEntry], for record: SeenAnimal,
                                 draftsByID: inout [UUID: Sighting]) -> Int {
        var added = 0
        let existing = record.allSightings
        var byBackupID = Dictionary(existing.compactMap { sighting in
            sighting.backupID.map { ($0, sighting) }
        }, uniquingKeysWith: { first, _ in first })
        let byDetails = Dictionary(grouping: existing, by: SightingDetails.init)
        var matched: Set<PersistentIdentifier> = []

        for item in entries {
            let details = SightingDetails(item)
            let target: Sighting
            if let id = item.backupID, let exact = byBackupID[id] {
                target = exact
            } else if let id = item.backupID, let draft = draftsByID.removeValue(forKey: id) {
                target = draft
                target.animal = record
                target.needsIdentification = false
            } else if let legacy = byDetails[details]?.first(where: { sighting in
                !matched.contains(sighting.persistentModelID)
                    && (item.backupID == nil || sighting.backupID == nil)
                    && (item.createdAt == nil || Self.sameArchiveSecond(sighting.createdAt, item.createdAt))
            }) {
                target = legacy
                if let id = item.backupID { target.backupID = id }
            } else {
                target = item.restore()
                insert(target)
                target.animal = record
                added += 1
            }
            matched.insert(target.persistentModelID)
            if let id = target.backupID { byBackupID[id] = target }
            importPhotos(item.photos ?? [], for: target)
        }
        return added
    }

    private func importPhotos(_ entries: [LifeListArchive.PhotoEntry], for sighting: Sighting) {
        guard !entries.isEmpty else { return }
        var remaining: [Data: Int] = [:]
        for photo in sighting.sortedPhotos {
            if let bytes = photo.imageData ?? photo.thumbnailData { remaining[bytes, default: 0] += 1 }
        }
        for item in entries {
            guard let bytes = item.imageData ?? item.thumbnailData else { continue }
            if remaining[bytes, default: 0] > 0 {
                remaining[bytes, default: 0] -= 1
            } else {
                let photo = SightingPhoto(imageData: item.imageData, thumbnailData: item.thumbnailData)
                photo.createdAt = item.createdAt
                insert(photo)
                photo.sighting = sighting
            }
        }
    }

    /// Version 1 used ISO 8601 dates with second precision. Match legacy copies one
    /// at a time by their full details and creation time so distinct sightings survive.
    private static func sameArchiveSecond(_ date: Date, _ archived: Date?) -> Bool {
        guard let archived else { return false }
        return floor(date.timeIntervalSince1970) == floor(archived.timeIntervalSince1970)
    }

    private struct SightingDetails: Hashable {
        let date: Double?
        let countryCode: String?
        let location: String?
        let latitude: Double?
        let longitude: Double?
        let notes: String?

        init(_ item: LifeListArchive.SightingEntry) {
            date = item.date.map { floor($0.timeIntervalSince1970) }
            countryCode = item.countryCode
            location = item.location
            latitude = item.latitude
            longitude = item.longitude
            notes = item.notes
        }

        init(_ sighting: Sighting) {
            date = sighting.date.map { floor($0.timeIntervalSince1970) }
            countryCode = sighting.countryCode
            location = sighting.location
            latitude = sighting.latitude
            longitude = sighting.longitude
            notes = sighting.notes
        }
    }

    /// Adds the archive's tags: matched to existing tags by name (the wishlist to the
    /// wishlist), and only animals not in the tag yet are added. Returns how many were added.
    private func importTags(_ entries: [LifeListArchive.TagEntry]) throws -> Int {
        var added = 0
        var existing = try fetch(FetchDescriptor<AnimalTag>(sortBy: [SortDescriptor(\.createdAt)]))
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
                existing.append(tag)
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

}
