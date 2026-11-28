import Foundation
import SQLite3

enum AnimalDatabaseError: LocalizedError {
    case open(String)
    case query(String)

    var errorDescription: String? {
        switch self {
        case .open(let message): "Could not open the animal database: \(message)"
        case .query(let message): "Database query failed: \(message)"
        }
    }
}

/// Owns the raw SQLite handle and closes it when released.
private final class SQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer

    init(url: URL) throws {
        var handle: OpaquePointer?
        // The catalog ships read-only inside the app bundle.
        let uri = url.absoluteString + "?immutable=1"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(handle)
            throw AnimalDatabaseError.open(message)
        }
        self.handle = handle
    }

    deinit {
        sqlite3_close(handle)
    }
}

/// A single result row.
private struct Row {
    let statement: OpaquePointer

    func int(_ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }

    func text(_ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: pointer)
    }

    func string(_ column: Int32) -> String {
        text(column) ?? ""
    }

    func double(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    func data(_ column: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard count > 0, let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }
}

/// Read-only access to the bundled catalog built by `DataPipeline/build_database.py`:
/// `AnimalGuide.sqlite` (taxa and regions) and `AnimalRanges.sqlite` (range shapes).
actor AnimalDatabase {
    private let connection: SQLiteConnection
    private let rangesConnection: SQLiteConnection?
    private var rangeQuantum: Double?
    /// Language used for vernacular names (falls back to English).
    let languageCode: String

    init(url: URL, rangesURL: URL?, languageCode: String) throws {
        self.connection = try SQLiteConnection(url: url)
        self.rangesConnection = try rangesURL.map(SQLiteConnection.init(url:))
        self.languageCode = languageCode
    }

    // MARK: Queries

    func info() throws -> [String: String] {
        let rows = try query("SELECT key, value FROM meta") { ($0.string(0), $0.string(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    func regions() throws -> [Region] {
        try query("""
            SELECT id, kind, name, iso_code, continent, subregion, parent_id, taxon_count
            FROM region
            """, map: Self.region)
    }

    /// All animals living in a region, most observed there first.
    func animals(in regionID: String) throws -> [Animal] {
        try query("""
            SELECT \(Self.animalColumns), rt.observation_count
            FROM region r
            JOIN region_taxon rt ON rt.region_key = r.key
            JOIN taxon t ON t.id = rt.taxon_id
            LEFT JOIN vernacular_name v ON v.taxon_id = t.id AND v.language = ?2
            WHERE r.id = ?1
            ORDER BY rt.observation_count DESC, t.observation_count DESC,
                     COALESCE(v.name, t.common_name, t.scientific_name) COLLATE NOCASE
            """, bindings: [.text(regionID), .text(languageCode)]) { row in
            var animal = Self.animal(row)
            animal.regionObservationCount = row.int(16)
            return animal
        }
    }

    func animal(id: Int) throws -> Animal? {
        try query("""
            SELECT \(Self.animalColumns)
            FROM taxon t
            LEFT JOIN vernacular_name v ON v.taxon_id = t.id AND v.language = ?2
            WHERE t.id = ?1
            """, bindings: [.int(id), .text(languageCode)], map: Self.animal).first
    }

    /// Classes, orders and families with their (localized) common names.
    /// Older catalogs without the `higher_taxon` table yield an empty list.
    func higherTaxa() throws -> [HigherTaxon] {
        let exists = try query(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'higher_taxon'"
        ) { $0.int(0) }.first ?? 0
        guard exists > 0 else { return [] }
        return try query("""
            SELECT h.id, h.rank, h.scientific_name, v.name, h.common_name
            FROM higher_taxon h
            LEFT JOIN vernacular_name v ON v.taxon_id = h.id AND v.language = ?1
            """, bindings: [.text(languageCode)]) { row in
            HigherTaxon(
                id: row.int(0),
                rank: TaxonRank(rawValue: row.string(1)) ?? .family,
                scientificName: row.string(2),
                localName: row.text(3),
                englishName: row.text(4)
            )
        }
    }

    /// Countries whose area overlaps the range of the given taxon.
    func countries(for taxonID: Int) throws -> [Region] {
        try query("""
            SELECT r.id, r.kind, r.name, r.iso_code, r.continent, r.subregion, r.parent_id, r.taxon_count
            FROM region_taxon rt
            JOIN region r ON r.key = rt.region_key
            WHERE rt.taxon_id = ?1 AND r.kind = 'country'
            """, bindings: [.int(taxonID)], map: Self.region)
    }

    /// The taxon's simplified range map, or nil if the ranges file is missing.
    func range(for taxonID: Int) throws -> RangeMap? {
        guard let rangesConnection else { return nil }
        if rangeQuantum == nil {
            rangeQuantum = try query("SELECT value FROM meta WHERE key = 'quantum'", on: rangesConnection) {
                Double($0.string(0))
            }.first ?? nil
        }
        let quantum = rangeQuantum ?? 0.02
        let rows = try query("""
            SELECT min_lon, min_lat, max_lon, max_lat, shape FROM taxon_range WHERE taxon_id = ?1
            """, on: rangesConnection, bindings: [.int(taxonID)]) { row in
            (bounds: (minLon: row.double(0), minLat: row.double(1), maxLon: row.double(2), maxLat: row.double(3)),
             shape: row.data(4))
        }
        guard let row = rows.first else { return nil }
        return try RangeMap(taxonID: taxonID, deflated: row.shape, quantum: quantum, bounds: row.bounds)
    }

    // MARK: Mapping

    private static let animalColumns = """
        t.id, t.scientific_name, v.name, t.common_name, t.rank, t.iconic_group,
        t.phylum, t.class, t."order", t.family, t.genus, t.region_count,
        t.endemic_country, t.endemic_subregion, t.endemic_continent, t.observation_count
        """

    private static func animal(_ row: Row) -> Animal {
        Animal(
            id: row.int(0),
            scientificName: row.string(1),
            localName: row.text(2),
            englishName: row.text(3),
            rank: row.text(4),
            group: AnimalGroup(iconicGroup: row.string(5)),
            phylum: row.text(6),
            className: row.text(7),
            order: row.text(8),
            family: row.text(9),
            genus: row.text(10),
            countryCount: row.int(11),
            endemicRegionIDs: [row.text(12), row.text(13), row.text(14)].compactMap { $0 },
            observationCount: row.int(15)
        )
    }

    private static func region(_ row: Row) -> Region {
        Region(
            id: row.string(0),
            kind: Region.Kind(rawValue: row.string(1)) ?? .country,
            name: row.string(2),
            isoCode: row.text(3),
            continent: row.text(4),
            subregion: row.text(5),
            parentID: row.text(6),
            taxonCount: row.int(7)
        )
    }

    // MARK: SQLite plumbing

    private enum Binding {
        case int(Int)
        case text(String)
    }

    /// SQLITE_TRANSIENT: SQLite copies bound strings immediately.
    private static var transient: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    private func query<T>(_ sql: String, on connection: SQLiteConnection? = nil,
                          bindings: [Binding] = [], map: (Row) -> T) throws -> [T] {
        let db = (connection ?? self.connection).handle
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw AnimalDatabaseError.query(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        for (offset, binding) in bindings.enumerated() {
            let index = Int32(offset + 1)
            switch binding {
            case .int(let value): sqlite3_bind_int64(statement, index, sqlite3_int64(value))
            case .text(let value): sqlite3_bind_text(statement, index, value, -1, Self.transient)
            }
        }

        var results: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                results.append(map(Row(statement: statement)))
            case SQLITE_DONE:
                return results
            default:
                throw AnimalDatabaseError.query(String(cString: sqlite3_errmsg(db)))
            }
        }
    }
}
