import CryptoKit
import Foundation

/// Personal observation exports from iNaturalist and eBird (including Merlin records
/// present in the eBird export). Everything is parsed and matched on the device.
struct ObservationCSV: Sendable {
    struct Observation: Sendable {
        let id: UUID
        let taxonID: Int?
        let scientificName: String?
        let label: String?
        let date: Date?
        let country: String?
        let place: String?
        let latitude: Double?
        let longitude: Double?
        let notes: String?
    }

    let observations: [Observation]

    enum ImportError: LocalizedError {
        case invalidCSV, unknownExport

        var errorDescription: String? {
            switch self {
            case .invalidCSV: String(localized: "This CSV file could not be read.")
            case .unknownExport: String(localized: "Choose an iNaturalist observations CSV or an eBird My Data CSV.")
            }
        }
    }

    init(data: Data) throws {
        guard let csv = String(data: data, encoding: .utf8) else { throw ImportError.invalidCSV }
        let rows = try Self.rows(in: csv)
        guard let header = rows.first else { throw ImportError.invalidCSV }
        let columns = Dictionary(header.enumerated().map { index, name in
            (name.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
                .lowercased(), index)
        }, uniquingKeysWith: { first, _ in first })
        let isEBird = columns["submission id"] != nil && columns["scientific name"] != nil && columns["date"] != nil
        let isINaturalist = columns["observed_on"] != nil
            && (columns["taxon_id"] != nil || columns["scientific_name"] != nil || columns["species_guess"] != nil)
        guard isEBird || isINaturalist else { throw ImportError.unknownExport }

        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.calendar = Calendar(identifier: .gregorian)
        date.dateFormat = "yyyy-MM-dd"
        date.isLenient = false

        var occurrences: [String: Int] = [:]
        observations = rows.dropFirst().compactMap { row in
            func field(_ name: String) -> String? {
                guard let index = columns[name], row.indices.contains(index) else { return nil }
                let value = row[index].trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
            let scientific = field(isEBird ? "scientific name" : "scientific_name")
            let label = field(isEBird ? "common name" : "common_name") ?? field("species_guess") ?? scientific
            let taxonID = isEBird ? nil : field("taxon_id").flatMap(Int.init)
            let dateText = field(isEBird ? "date" : "observed_on")
            let place = isEBird ? field("location") : (field("private_place_guess") ?? field("place_guess"))
            let notes = isEBird ? (field("species comments") ?? field("checklist comments")) : field("description")
            let state = isEBird ? field("state/province") : nil
            let firstStatePart = state?.split(separator: "-").first.map(String.init)
            let country = firstStatePart.flatMap { $0.count == 2 ? $0.uppercased() : nil }
            let obscured = ["true", "t", "yes", "1"].contains(field("coordinates_obscured")?.lowercased() ?? "")
            let privateLatitude = Self.coordinate(field("private_latitude"), within: -90...90)
            let privateLongitude = Self.coordinate(field("private_longitude"), within: -180...180)
            let hasPrivatePoint = privateLatitude != nil && privateLongitude != nil
            let latitude = hasPrivatePoint ? privateLatitude : Self.coordinate(
                obscured ? nil : field("latitude"), within: -90...90
            )
            let longitude = hasPrivatePoint ? privateLongitude : Self.coordinate(
                obscured ? nil : field("longitude"), within: -180...180
            )
            guard taxonID != nil || label != nil || dateText != nil || place != nil || notes != nil else { return nil }

            let source: String
            if !isEBird, let id = field("id") ?? field("uuid") ?? field("url") {
                // Stable across repeated exports, even if an observation's identification changes.
                let observationID = URL(string: id).flatMap { url in
                    url.host?.hasSuffix("inaturalist.org") == true ? Int(url.lastPathComponent) : nil
                }.map { String($0) } ?? id
                source = "inaturalist:\(observationID)"
            } else {
                let prefix = isEBird ? "ebird" : "inaturalist-row"
                let fields = [prefix, field("submission id") ?? "", scientific?.lowercased() ?? label ?? "",
                              dateText ?? "", field("time") ?? "", place ?? ""]
                let base = fields.map { "\($0.utf8.count):\($0)" }.joined()
                let occurrence = occurrences[base, default: 0]
                occurrences[base] = occurrence + 1
                source = "\(base):\(occurrence)"
            }

            return Observation(id: Self.stableID(source), taxonID: taxonID, scientificName: scientific,
                               label: label, date: dateText.flatMap { date.date(from: String($0.prefix(10))) },
                               country: country, place: place, latitude: longitude == nil ? nil : latitude,
                               longitude: latitude == nil ? nil : longitude, notes: notes)
        }
    }

    private static func coordinate(_ value: String?, within bounds: ClosedRange<Double>) -> Double? {
        guard let value, let number = Double(value), bounds.contains(number) else { return nil }
        return number
    }

    private static func stableID(_ value: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// RFC 4180 quoting, including embedded commas, doubled quotes and multiline notes.
    private static func rows(in csv: String) throws -> [[String]] {
        enum State { case start, unquoted, quoted, closingQuote }
        var state = State.start
        var result: [[String]] = []
        var row: [String] = []
        var field = ""
        let normalized = csv.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for character in normalized {
            switch (state, character) {
            case (.start, "\""):
                state = .quoted
            case (.quoted, "\""):
                state = .closingQuote
            case (.closingQuote, "\""):
                field.append(character)
                state = .quoted
            case (.quoted, _):
                field.append(character)
            case (_, ","):
                row.append(field)
                field = ""
                state = .start
            case (_, "\n"):
                row.append(field)
                result.append(row)
                row = []
                field = ""
                state = .start
            case (.closingQuote, _), (.unquoted, "\""):
                throw ImportError.invalidCSV
            default:
                field.append(character)
                state = .unquoted
            }
        }
        guard state != .quoted else { throw ImportError.invalidCSV }
        if state != .start || !row.isEmpty {
            row.append(field)
            result.append(row)
        }
        return result
    }
}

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
                backupID: observation.id, date: observation.date, countryCode: observation.country,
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
