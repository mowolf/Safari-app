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
    }

    var format = LifeListArchive.formatName
    var version = LifeListArchive.currentVersion
    var exportedAt = Date.now
    var animals: [Entry]

    init(records: [SeenAnimal]) {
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
                                        createdAt: sighting.createdAt)
                      })
            }
    }

    var sightingCount: Int { animals.reduce(0) { $0 + $1.sightings.count } }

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

            var known = Set(record.sightings.map(Self.sightingKey))
            for item in entry.sightings {
                let sighting = Sighting(date: item.date, countryCode: item.countryCode, location: item.location,
                                        latitude: item.latitude, longitude: item.longitude)
                if let createdAt = item.createdAt { sighting.createdAt = createdAt }
                let key = Self.sightingKey(sighting)
                guard !known.contains(key) else { continue }
                known.insert(key)
                insert(sighting)
                sighting.animal = record
                result.newSightings += 1
            }
        }
        try save()
        return result
    }

    /// Identifies a sighting for de-duplication when the same file is imported twice.
    private static func sightingKey(_ sighting: Sighting) -> String {
        let date = sighting.date.map { String(Int($0.timeIntervalSince1970 / 60)) } ?? "-"
        let lat = sighting.latitude.map { String(format: "%.5f", $0) } ?? "-"
        let lon = sighting.longitude.map { String(format: "%.5f", $0) } ?? "-"
        return [date, sighting.countryCode ?? "-", sighting.location ?? "-", lat, lon].joined(separator: "|")
    }
}
