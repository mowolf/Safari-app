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

    /// Attaches a companion catalog file (`AnimalNames.sqlite`, `AnimalSounds.sqlite`) read-only.
    /// Its tables resolve without a schema name, as if they were in this file.
    func attach(_ url: URL, as name: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "ATTACH DATABASE ?1 AS \(name)", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw AnimalDatabaseError.open(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(statement) }
        let uri = url.absoluteString + "?immutable=1"
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, uri, -1, transient)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw AnimalDatabaseError.open(String(cString: sqlite3_errmsg(handle)))
        }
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

    func optionalInt(_ column: Int32) -> Int? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, column))
    }

    func optionalDouble(_ column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }

    func data(_ column: Int32) -> Data {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard count > 0, let pointer = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }
}

/// Read-only access to the bundled catalog built by `DataPipeline/build_database.py`:
/// `AnimalGuide.sqlite` (taxa and regions) and `AnimalRanges.sqlite` (range shapes), with
/// `AnimalNames.sqlite` and `AnimalSounds.sqlite` attached (split off to keep each file under
/// GitHub's 100 MB limit).
actor AnimalDatabase {
    private let connection: SQLiteConnection
    private let rangesConnection: SQLiteConnection?
    private var rangeQuantum: Double?
    /// Taxa with a range map, read once.
    private var mappedTaxa: Set<Int>?
    /// Whether the ranges file has `range_source` (maps not from the geomodel).
    private var hasRangeSources: Bool?
    /// Language used for vernacular names (falls back to English).
    let languageCode: String
    /// SQL for the worldwide / per-region observation counts. Catalogs built
    /// before these columns existed get a constant 0, so the app still works.
    private let taxonObservationsSQL: String
    private let regionObservationsSQL: String
    /// `t.growth_form` in the plant catalog, NULL elsewhere.
    private let growthFormSQL: String
    /// `rt.introduced` (native 0 / introduced 1 / invasive 2: `plant_native_status.py`, `griis.py`), NULL elsewhere.
    private let introducedSQL: String
    /// Seasons, mushroom features and uses of plants (`plant_trait`); only in the plant catalog.
    private let hasPlantTraits: Bool
    /// USDA PLANTS columns of `plant_trait` (`usda_plants.py`), or NULLs in older catalogs.
    private let usdaPlantSQL: String
    /// Months animals are seen (`taxon_season`, `animal_seasons.py`); only in the animal catalog.
    private let hasSeasons: Bool
    /// Food web from GloBI (`taxon_interaction`, `globi.py`).
    private let hasInteractions: Bool
    /// `t.domestic` (domestic animals, `domestic_taxa.py`), 0 in catalogs without it.
    private let domesticSQL: String
    private var domesticIDs: Set<Int>?
    /// Catalogs built before `build_traits.py` existed have no trait table.
    private let hasTraits: Bool
    private let hasPlumageVariants: Bool
    /// Bundled lists of iNaturalist recordings (`inat_sounds.py`); older catalogs have none.
    private let hasSounds: Bool
    /// `taxon_sound.page_url` (recordings from archives without a numeric page id), or NULL.
    private let soundPageSQL: String
    /// Trait columns selected (life history columns are NULL in older catalogs).
    private let traitColumns: String
    /// Wikipedia article titles per language (`build_links.py`); older catalogs have none.
    private let hasWikipediaTitles: Bool
    /// Other names besides the preferred one (`vernacular_names.py`); older catalogs have none.
    private let hasNameVariants: Bool
    /// Where the notes read from Wikipedia (`taxon_note`) are: `AnimalNotes.sqlite`, else the
    /// catalog itself (older builds); nil when there are none.
    private let notesConnection: SQLiteConnection?

    init(url: URL, rangesURL: URL?, notesURL: URL? = nil, companionURLs: [URL] = [],
         languageCode: String) throws {
        let connection = try SQLiteConnection(url: url)
        for (index, companion) in companionURLs.enumerated() {
            try connection.attach(companion, as: "companion\(index)")
        }
        self.connection = connection
        self.rangesConnection = try rangesURL.map(SQLiteConnection.init(url:))
        let notes = try notesURL.map(SQLiteConnection.init(url:))
        self.languageCode = languageCode
        let taxonColumns = Self.columns(of: "taxon", in: connection)
        let regionTaxonColumns = Self.columns(of: "region_taxon", in: connection)
        self.taxonObservationsSQL = taxonColumns.contains("observation_count") ? "t.observation_count" : "0"
        self.regionObservationsSQL = regionTaxonColumns.contains("observation_count") ? "rt.observation_count" : "0"
        self.growthFormSQL = taxonColumns.contains("growth_form") ? "t.growth_form" : "NULL"
        self.domesticSQL = taxonColumns.contains("domestic") ? "t.domestic" : "0"
        self.introducedSQL = regionTaxonColumns.contains("introduced") ? "rt.introduced" : "NULL"
        let plantTraitColumns = Self.columns(of: "plant_trait", in: connection)
        self.hasPlantTraits = !plantTraitColumns.isEmpty
        self.usdaPlantSQL = ["flower_color", "fruit_color", "height_m", "toxicity", "evergreen"]
            .map { plantTraitColumns.contains($0) ? $0 : "NULL" }.joined(separator: ", ")
        self.hasSeasons = !Self.columns(of: "taxon_season", in: connection).isEmpty
        self.hasInteractions = !Self.columns(of: "taxon_interaction", in: connection).isEmpty
        let traitTableColumns = Self.columns(of: "taxon_trait", in: connection)
        self.hasTraits = !traitTableColumns.isEmpty
        self.hasPlumageVariants = !Self.columns(of: "taxon_plumage", in: connection).isEmpty
        let soundColumns = Self.columns(of: "taxon_sound", in: connection)
        self.hasSounds = !soundColumns.isEmpty
        self.soundPageSQL = soundColumns.contains("page_url") ? "page_url" : "NULL"
        let lifeColumns = Self.lifeHistoryColumns.map { traitTableColumns.contains($0) ? "tt.\($0)" : "NULL" }
        self.traitColumns = ([Self.baseTraitColumns] + lifeColumns).joined(separator: ", ")
        self.hasWikipediaTitles = !Self.columns(of: "taxon_wiki", in: connection).isEmpty
        self.hasNameVariants = !Self.columns(of: "vernacular_variant", in: connection).isEmpty
        if let notes, !Self.columns(of: "taxon_note", in: notes).isEmpty {
            self.notesConnection = notes
        } else {
            self.notesConnection = Self.columns(of: "taxon_note", in: connection).isEmpty ? nil : connection
        }
    }

    /// Column names of a table (empty if it does not exist).
    private static func columns(of table: String, in connection: SQLiteConnection) -> Set<String> {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection.handle, "PRAGMA table_info(\(table))", -1, &statement, nil) == SQLITE_OK,
              let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = sqlite3_column_text(statement, 1) {
                names.insert(String(cString: name))
            }
        }
        return names
    }

    /// Sort terms for the observation counts; empty for older catalogs (a bare
    /// `0` in ORDER BY would mean "column 0" to SQLite).
    private var observationOrderSQL: String {
        [regionObservationsSQL, taxonObservationsSQL]
            .filter { $0 != "0" }
            .map { "\($0) DESC, " }
            .joined()
    }

    private var animalColumns: String {
        """
        t.id, t.scientific_name, v.name, t.common_name, t.rank, t.iconic_group,
        t.phylum, t.class, t."order", t.family, t.genus, t.region_count,
        t.endemic_country, t.endemic_subregion, t.endemic_continent, \(taxonObservationsSQL),
        \(growthFormSQL), \(domesticSQL)
        """
    }

    // MARK: Queries

    func info() throws -> [String: String] {
        let rows = try query("SELECT key, value FROM meta") { ($0.string(0), $0.string(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// The catalog's regions, with the world as the parent of the continents.
    func regions() throws -> [Region] {
        try query("""
            SELECT 'world', 'world', 'World', NULL, NULL, (SELECT count(*) FROM taxon)
            UNION ALL
            SELECT id, kind, name, iso_code, COALESCE(parent_id, CASE kind WHEN 'continent' THEN 'world' END),
                   taxon_count
            FROM region
            """, map: Self.region)
    }

    /// All animals living in a region, most observed there first.
    func animals(in regionID: String) throws -> [Animal] {
        if regionID == Region.worldID { return try allAnimals() }
        return try query("""
            SELECT \(animalColumns), \(regionObservationsSQL), \(introducedSQL)
            FROM region r
            JOIN region_taxon rt ON rt.region_key = r.key
            JOIN taxon t ON t.id = rt.taxon_id
            LEFT JOIN vernacular_name v ON v.taxon_id = t.id AND v.language = ?2
            WHERE r.id = ?1
            ORDER BY \(observationOrderSQL)COALESCE(v.name, t.common_name, t.scientific_name) COLLATE NOCASE
            """, bindings: [.text(regionID), .text(languageCode)]) { row in
            var animal = Self.animal(row)
            animal.regionObservationCount = row.int(18)
            animal.nativeStatus = row.optionalInt(19).flatMap(NativeStatus.init(rawValue:))
            return animal
        }
    }

    /// Every animal in the catalog, most observed first; their region count is the worldwide one.
    private func allAnimals() throws -> [Animal] {
        try query("""
            SELECT \(animalColumns)
            FROM taxon t
            LEFT JOIN vernacular_name v ON v.taxon_id = t.id AND v.language = ?1
            ORDER BY \(taxonObservationsSQL == "0" ? "" : "\(taxonObservationsSQL) DESC, ")COALESCE(v.name, t.common_name, t.scientific_name) COLLATE NOCASE
            """, bindings: [.text(languageCode)]) { row in
            var animal = Self.animal(row)
            animal.regionObservationCount = animal.observationCount
            return animal
        }
    }

    func animal(id: Int) throws -> Animal? {
        try query("""
            SELECT \(animalColumns)
            FROM taxon t
            LEFT JOIN vernacular_name v ON v.taxon_id = t.id AND v.language = ?2
            WHERE t.id = ?1
            """, bindings: [.int(id), .text(languageCode)], map: Self.animal).first
    }

    /// Reads the ranks for saved animals in batches, without touching the life list or network.
    func taxonomy(for ids: [Int]) throws -> [Int: AnimalTaxonomy] {
        var result: [Int: AnimalTaxonomy] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            try Task.checkCancellation()
            let batch = ids[start..<min(start + 500, ids.count)]
            let placeholders = batch.map { _ in "?" }.joined(separator: ",")
            let rows = try query("""
                SELECT id, iconic_group, class, "order", family
                FROM taxon WHERE id IN (\(placeholders))
                """, bindings: batch.map { .int($0) }) { row in
                (row.int(0), AnimalTaxonomy(group: AnimalGroup(iconicGroup: row.string(1)),
                                           className: row.text(2), order: row.text(3), family: row.text(4)))
            }
            for (id, taxonomy) in rows { result[id] = taxonomy }
        }
        return result
    }

    /// Local catalog search for attaching an animal to a sighting without a network connection.
    func searchAnimals(named name: String) throws -> [Animal] {
        // Other names too, e.g. "Aaskrähe" finds the Rabenkrähe.
        let variantMatch = hasNameVariants
            ? "OR t.id IN (SELECT taxon_id FROM vernacular_variant WHERE language IN (?2, 'en') AND instr(lower(name), lower(?1)) > 0)"
            : ""
        return try query("""
            SELECT \(animalColumns)
            FROM taxon t
            LEFT JOIN vernacular_name v ON v.taxon_id = t.id AND v.language = ?2
            WHERE instr(lower(t.scientific_name), lower(?1)) > 0
               OR instr(lower(t.common_name), lower(?1)) > 0
               OR instr(lower(v.name), lower(?1)) > 0
               \(variantMatch)
            ORDER BY
                CASE WHEN lower(?1) IN (lower(t.scientific_name), lower(t.common_name), lower(v.name))
                     THEN 0 ELSE 1 END,
                t.observation_count DESC, t.id
            LIMIT 50
            """, bindings: [.text(name), .text(languageCode)], map: Self.animal)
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

    private static let baseTraitColumns = """
        tt.taxon_id, tt.mass_g, tt.length_cm, tt.length_kind, tt.wingspan_cm, tt.sex_size, tt.sex_looks,
        tt.colors, tt.patterns, tt.habitats, tt.lifestyle, tt.activity, tt.diet, tt.migration, tt.biomes, tt.sources
        """

    /// Read after the base columns, from index 16 on.
    private static let lifeHistoryColumns = [
        "lifespan_y", "young", "broods_per_year", "gestation_d", "incubation_d", "maturity_d", "group_size",
        "home_range_km2", "birth", "depth_min_m", "depth_max_m", "danger", "iucn_status",
        "weaning_d", "hibernates", "elevation_min_m", "elevation_max_m", "openness", "nest",
        "social", "parental_care", "life_cycle", "larval_diet", "development_d", "adult_lifespan_d", "lifespan_typical_y",
        "habitat_moisture", "habitat_light",
    ]

    /// Traits of every animal living in a region, keyed by taxon id.
    func traits(in regionID: String) throws -> [Int: AnimalTraits] {
        guard hasTraits else { return [:] }
        if regionID == Region.worldID {
            let rows = try query("SELECT \(traitColumns) FROM taxon_trait tt") { ($0.int(0), Self.traits($0)) }
            return Dictionary(rows, uniquingKeysWith: { first, _ in first })
        }
        let rows = try query("""
            SELECT \(traitColumns)
            FROM region r
            JOIN region_taxon rt ON rt.region_key = r.key
            JOIN taxon_trait tt ON tt.taxon_id = rt.taxon_id
            WHERE r.id = ?1
            """, bindings: [.text(regionID)]) { ($0.int(0), Self.traits($0)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Catalog traits for saved animals, including those outside the selected regions.
    func traits(for ids: [Int]) throws -> [Int: AnimalTraits] {
        guard hasTraits else { return [:] }
        var result: [Int: AnimalTraits] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            try Task.checkCancellation()
            let batch = ids[start..<min(start + 500, ids.count)]
            let placeholders = batch.map { _ in "?" }.joined(separator: ",")
            let rows = try query("""
                SELECT \(traitColumns) FROM taxon_trait tt
                WHERE tt.taxon_id IN (\(placeholders))
                """, bindings: batch.map { .int($0) }) { ($0.int(0), Self.traits($0)) }
            for (id, value) in rows { result[id] = value }
        }
        return result
    }

    func traits(for taxonID: Int) throws -> AnimalTraits? {
        guard hasTraits else { return nil }
        guard var traits = try query("SELECT \(traitColumns) FROM taxon_trait tt WHERE tt.taxon_id = ?1",
                                     bindings: [.int(taxonID)], map: Self.traits).first else { return nil }
        if hasPlumageVariants {
            traits.plumageVariants = try query("""
                SELECT sex, morph, colors FROM taxon_plumage WHERE taxon_id = ?1 ORDER BY position
                """, bindings: [.int(taxonID)]) { row in
                PlumageVariant(sex: PlumageVariant.Sex(rawValue: row.string(0)), morph: row.text(1),
                               colors: AnimalTraits.list(row.text(2)))
            }
        }
        if let notesConnection {
            let language = ContentLanguage.preferred == "de" ? "de" : "en"
            traits.notes = try query("""
                SELECT kind, text FROM taxon_note WHERE taxon_id = ?1 AND language = ?2 ORDER BY position
                """, on: notesConnection, bindings: [.int(taxonID), .text(language)]) { row in
                AnimalNote.Kind(rawValue: row.string(0)).map { AnimalNote(kind: $0, text: row.string(1)) }
            }.compactMap { $0 }
        }
        return traits
    }

    /// What a species eats, what eats it, which flowers it visits and what lives on it, most
    /// records first per relation.
    func interactions(for taxonID: Int) throws -> [TaxonInteraction] {
        guard hasInteractions else { return [] }
        return try query("""
            SELECT relation, partner_id, partner_kingdom, records FROM taxon_interaction
            WHERE taxon_id = ?1 ORDER BY relation, records DESC
            """, bindings: [.int(taxonID)]) { row in
            InteractionRelation(rawValue: row.string(0)).flatMap { relation in
                Kingdom(rawValue: row.string(2)).map {
                    TaxonInteraction(relation: relation, partnerID: Int(row.int(1)), partnerKingdom: $0,
                                     records: Int(row.int(3)))
                }
            }
        }.compactMap { $0 }
    }

    /// The months an animal is seen (nil without enough observations, and for plants).
    func season(for taxonID: Int) throws -> AnimalSeason? {
        guard hasSeasons else { return nil }
        return try query("SELECT months, hemisphere FROM taxon_season WHERE taxon_id = ?1",
                         bindings: [.int(taxonID)]) { row in
            PlantTraits.months(row.text(0)).map { AnimalSeason(months: $0, southernHemisphere: row.text(1) == "S") }
        }.first ?? nil
    }

    /// Seasons, mushroom features and uses of a plant or fungus (nil for animals and plants
    /// without any).
    func plantTraits(for taxonID: Int) throws -> PlantTraits? {
        guard hasPlantTraits else { return nil }
        return try query("""
            SELECT flowering, fruiting, season_hemisphere, hymenium, cap, attachment, stipe, spore_print,
                   ecology, edibility, uses, sources, \(usdaPlantSQL)
            FROM plant_trait WHERE taxon_id = ?1
            """, bindings: [.int(taxonID)]) { row in
            PlantTraits(
                flowering: PlantTraits.months(row.text(0)),
                fruiting: PlantTraits.months(row.text(1)),
                southernHemisphere: row.text(2) == "S",
                hymenium: AnimalTraits.list(row.text(3)),
                capShapes: AnimalTraits.list(row.text(4)),
                attachment: AnimalTraits.list(row.text(5)),
                stipe: AnimalTraits.list(row.text(6)),
                sporePrint: AnimalTraits.list(row.text(7)),
                ecology: AnimalTraits.list(row.text(8)),
                edibility: AnimalTraits.list(row.text(9)),
                uses: AnimalTraits.list(row.text(10)),
                flowerColor: PlantColor(usda: row.text(12)),
                fruitColor: PlantColor(usda: row.text(13)),
                heightMeters: row.optionalDouble(14),
                toxicity: row.text(15).flatMap(PlantToxicity.init(rawValue:)),
                evergreen: row.optionalInt(16).map { $0 != 0 },
                sources: row.text(11)?.split(separator: ",").map(String.init) ?? []
            )
        }.first
    }

    /// Where a plant is native or introduced, by region id ("country:DE": .native); empty
    /// for catalogs without the WCVP status and for taxa without a record.
    func nativeStatuses(for taxonID: Int) throws -> [String: NativeStatus] {
        guard introducedSQL != "NULL" else { return [:] }
        let rows = try query("""
            SELECT r.id, rt.introduced FROM region_taxon rt JOIN region r ON r.key = rt.region_key
            WHERE rt.taxon_id = ?1 AND rt.introduced IS NOT NULL
            """, bindings: [.int(taxonID)]) { row in
            (row.string(0), row.optionalInt(1).flatMap(NativeStatus.init(rawValue:)))
        }
        var result: [String: NativeStatus] = [:]
        for (id, status) in rows { if let status { result[id] = status } }
        return result
    }

    /// The first recording the licence policy allows for every animal that has one, for the
    /// speaker buttons in animal lists (about 12,000 animals, so read once).
    func firstPlayableSounds() throws -> [Int: TaxonSound] {
        guard hasSounds else { return [:] }
        var result: [Int: TaxonSound] = [:]
        let rows = try query("""
            SELECT taxon_id, sound_id, observation_id, url, license, attribution, \(soundPageSQL)
            FROM taxon_sound
            ORDER BY taxon_id, position
            """, bindings: []) { row -> (Int, TaxonSound?) in
            let path = row.string(3)
            let url = path.hasPrefix("https://") ? URL(string: path) : URL(string: Self.soundURLPrefix + path)
            return (row.int(0), url.map {
                TaxonSound(id: row.int(1), url: $0, attribution: row.string(5), license: row.string(4),
                           observationID: row.int(2), pageURL: row.text(6).flatMap(URL.init(string:)))
            })
        }
        for (taxonID, sound) in rows where result[taxonID] == nil {
            if let sound, sound.isAllowed { result[taxonID] = sound }
        }
        return result
    }

    /// Bundled recordings of the given animals, in their curated order. Animals without
    /// recordings are left out.
    func sounds(for ids: [Int]) throws -> [Int: TaxonSounds] {
        guard hasSounds else { return [:] }
        var recordings: [Int: [TaxonSound]] = [:]
        var counts: [Int: Int] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            try Task.checkCancellation()
            let batch = ids[start..<min(start + 500, ids.count)]
            let placeholders = batch.map { _ in "?" }.joined(separator: ",")
            let rows = try query("""
                SELECT s.taxon_id, s.sound_id, s.observation_id, s.url, s.license, s.attribution,
                       COALESCE(c.observations, 0), \(soundPageSQL == "NULL" ? "NULL" : "s.page_url")
                FROM taxon_sound s LEFT JOIN taxon_sound_count c ON c.taxon_id = s.taxon_id
                WHERE s.taxon_id IN (\(placeholders))
                ORDER BY s.taxon_id, s.position
                """, bindings: batch.map { .int($0) }) { row -> (Int, TaxonSound?, Int) in
                let path = row.string(3)
                let url = path.hasPrefix("https://") ? URL(string: path) : URL(string: Self.soundURLPrefix + path)
                let sound = url.map {
                    TaxonSound(id: row.int(1), url: $0, attribution: row.string(5), license: row.string(4),
                               observationID: row.int(2), pageURL: row.text(7).flatMap(URL.init(string:)))
                }
                return (row.int(0), sound, row.int(6))
            }
            for (taxonID, sound, count) in rows {
                if let sound { recordings[taxonID, default: []].append(sound) }
                counts[taxonID] = count
            }
        }
        return recordings.reduce(into: [:]) { result, entry in
            result[entry.key] = TaxonSounds(sounds: entry.value, observationCount: counts[entry.key] ?? 0)
        }
    }

    /// `taxon_sound.url` is stored relative to this unless it is a full URL.
    private static let soundURLPrefix = "https://static.inaturalist.org/sounds/"

    /// Vernacular names of a taxon by language code ("en": "Lion", "de": "Löwe").
    func names(for taxonID: Int) throws -> [String: String] {
        let rows = try query("""
            SELECT 'en', common_name FROM taxon WHERE id = ?1 AND common_name IS NOT NULL
            UNION ALL
            SELECT language, name FROM vernacular_name WHERE taxon_id = ?1
            """, bindings: [.int(taxonID)]) { ($0.string(0), $0.string(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Other names of a taxon besides the preferred one, by language code, the established
    /// ones first ("en": ["African Lion", "Lioness"], "de": ["Afrikanischer Löwe", "Leu"]).
    func nameVariants(for taxonID: Int) throws -> [String: [String]] {
        guard hasNameVariants else { return [:] }
        let rows = try query("""
            SELECT language, name FROM vernacular_variant WHERE taxon_id = ?1 ORDER BY language, position
            """, bindings: [.int(taxonID)]) { ($0.string(0), $0.string(1)) }
        return Dictionary(grouping: rows, by: \.0).mapValues { $0.map(\.1) }
    }

    /// Every taxon's other names in the app's language and English, joined with spaces, so a
    /// search for "Aaskrähe" also finds the Rabenkrähe.
    func searchableNameVariants() throws -> [Int: String] {
        guard hasNameVariants else { return [:] }
        let rows = try query(
            "SELECT taxon_id, group_concat(name, ' ') FROM vernacular_variant WHERE language IN (?1, 'en') GROUP BY taxon_id",
            bindings: [.text(languageCode)]) { ($0.int(0), $0.string(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Wikipedia article titles of a taxon by language code ("en": "Lion", "de": "Löwe").
    func wikipediaTitles(for taxonID: Int) throws -> [String: String] {
        guard hasWikipediaTitles else { return [:] }
        let rows = try query("SELECT language, title FROM taxon_wiki WHERE taxon_id = ?1",
                             bindings: [.int(taxonID)]) { ($0.string(0), $0.string(1)) }
        return Dictionary(rows, uniquingKeysWith: { first, _ in first })
    }

    /// Countries whose area overlaps the range of the given taxon.
    func countries(for taxonID: Int) throws -> [Region] {
        try query("""
            SELECT r.id, r.kind, r.name, r.iso_code, r.parent_id, r.taxon_count
            FROM region_taxon rt
            JOIN region r ON r.key = rt.region_key
            WHERE rt.taxon_id = ?1 AND r.kind = 'country'
            """, bindings: [.int(taxonID)], map: Self.region)
    }

    /// iNaturalist observations in a country of those of the taxa that live there (the others
    /// are left out).
    func observations(of ids: [Int], inCountry code: String) throws -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            try Task.checkCancellation()
            let batch = ids[start..<min(start + 500, ids.count)]
            let placeholders = batch.map { _ in "?" }.joined(separator: ",")
            let rows = try query("""
                SELECT rt.taxon_id, \(regionObservationsSQL)
                FROM region_taxon rt
                JOIN region r ON r.key = rt.region_key
                WHERE r.kind = 'country' AND r.iso_code = ? COLLATE NOCASE
                    AND rt.taxon_id IN (\(placeholders))
                """, bindings: [.text(code)] + batch.map { .int($0) }) { ($0.int(0), $0.int(1)) }
            for (id, count) in rows { counts[id] = max(counts[id] ?? 0, count) }
        }
        return counts
    }

    /// Uses the same bundled country membership as the Explore catalog.
    func rangeCountries(for ids: [Int]) throws -> [Int: Set<String>] {
        var countries: [Int: Set<String>] = [:]
        for start in stride(from: 0, to: ids.count, by: 500) {
            try Task.checkCancellation()
            let batch = ids[start..<min(start + 500, ids.count)]
            let placeholders = batch.map { _ in "?" }.joined(separator: ",")
            let rows = try query("""
                SELECT rt.taxon_id, r.iso_code
                FROM region_taxon rt
                JOIN region r ON r.key = rt.region_key
                WHERE r.kind = 'country' AND r.iso_code IS NOT NULL
                    AND rt.taxon_id IN (\(placeholders))
                """, bindings: batch.map { .int($0) }) { ($0.int(0), $0.string(1)) }
            for (id, country) in rows { countries[id, default: []].insert(country.uppercased()) }
        }
        return countries
    }

    private func quantum(_ rangesConnection: SQLiteConnection) throws -> Double {
        if rangeQuantum == nil {
            rangeQuantum = try query("SELECT value FROM meta WHERE key = 'quantum'", on: rangesConnection) {
                Double($0.string(0))
            }.first ?? nil
        }
        return rangeQuantum ?? 0.02
    }

    /// Ids of the taxa whose range includes the point (within `tolerance` degrees),
    /// limited to `candidates` when given. Empty if the ranges file is missing.
    func taxa(atLatitude latitude: Double, longitude: Double, tolerance: Double,
              among candidates: Set<Int>? = nil) throws -> Set<Int> {
        guard let rangesConnection else { return [] }
        let quantum = try quantum(rangesConnection)
        var ids: Set<Int> = []
        var statement: OpaquePointer?
        let sql = """
            SELECT taxon_id, min_lon, min_lat, max_lon, max_lat, shape FROM taxon_range
            WHERE min_lon <= ?1 + ?3 AND max_lon >= ?1 - ?3 AND min_lat <= ?2 + ?3 AND max_lat >= ?2 - ?3
            """
        guard sqlite3_prepare_v2(rangesConnection.handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw AnimalDatabaseError.query(String(cString: sqlite3_errmsg(rangesConnection.handle)))
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, longitude)
        sqlite3_bind_double(statement, 2, latitude)
        sqlite3_bind_double(statement, 3, tolerance)
        // Decode one shape at a time instead of collecting thousands of candidates first.
        while sqlite3_step(statement) == SQLITE_ROW {
            let row = Row(statement: statement)
            if let candidates, !candidates.contains(row.int(0)) { continue }
            let bounds = (minLon: row.double(1), minLat: row.double(2), maxLon: row.double(3), maxLat: row.double(4))
            guard let range = try? RangeMap(taxonID: row.int(0), deflated: row.data(5), quantum: quantum, bounds: bounds)
            else { continue }
            if range.contains(latitude: latitude, longitude: longitude, tolerance: tolerance) {
                ids.insert(range.taxonID)
            }
        }
        return ids
    }

    /// The taxa that have a range map (empty if the ranges file is missing).
    func taxaWithRangeMaps() throws -> Set<Int> {
        if let mappedTaxa { return mappedTaxa }
        guard let rangesConnection else { return [] }
        let ids = Set(try query("SELECT taxon_id FROM taxon_range", on: rangesConnection) { $0.int(0) })
        mappedTaxa = ids
        return ids
    }

    /// Domestic animals (`taxon.domestic`); empty in catalogs without the column.
    func domesticTaxa() throws -> Set<Int> {
        if let domesticIDs { return domesticIDs }
        let ids = domesticSQL == "0" ? [] : Set(try query("SELECT id FROM taxon WHERE domestic = 1") { $0.int(0) })
        domesticIDs = ids
        return ids
    }

    /// The taxon's simplified range map, or nil if the ranges file is missing.
    func range(for taxonID: Int) throws -> RangeMap? {
        guard let rangesConnection else { return nil }
        let quantum = try quantum(rangesConnection)
        let rows = try query("""
            SELECT min_lon, min_lat, max_lon, max_lat, shape FROM taxon_range WHERE taxon_id = ?1
            """, on: rangesConnection, bindings: [.int(taxonID)]) { row in
            (bounds: (minLon: row.double(0), minLat: row.double(1), maxLon: row.double(2), maxLat: row.double(3)),
             shape: row.data(4))
        }
        guard let row = rows.first else { return nil }
        var range = try RangeMap(taxonID: taxonID, deflated: row.shape, quantum: quantum, bounds: row.bounds)
        if hasRangeSources == nil {
            hasRangeSources = !Self.columns(of: "range_source", in: rangesConnection).isEmpty
        }
        if hasRangeSources == true {
            range.source = try query("SELECT source FROM range_source WHERE taxon_id = ?1", on: rangesConnection,
                                     bindings: [.int(taxonID)]) { $0.string(0) }.first
        }
        return range
    }

    // MARK: Mapping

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
            observationCount: row.int(15),
            growthForm: row.text(16),
            isDomestic: row.int(17) != 0
        )
    }

    private static func traits(_ row: Row) -> AnimalTraits {
        AnimalTraits(
            massGrams: row.optionalDouble(1),
            lengthCentimeters: row.optionalDouble(2),
            lengthKind: row.text(3).flatMap(LengthKind.init(rawValue:)),
            wingspanCentimeters: row.optionalDouble(4),
            sexSize: row.text(5).flatMap(SexSizeDifference.init(rawValue:)),
            sexLooks: row.text(6).flatMap(SexLooks.init(rawValue:)),
            colors: AnimalTraits.list(row.text(7)),
            patterns: AnimalTraits.list(row.text(8)),
            habitats: AnimalTraits.list(row.text(9)),
            lifestyle: AnimalTraits.list(row.text(10)),
            activity: AnimalTraits.list(row.text(11)),
            diet: AnimalTraits.list(row.text(12)),
            migration: row.optionalDouble(13).flatMap { Migration(rawValue: Int($0)) },
            biomes: AnimalTraits.biomeShares(row.text(14)),
            lifespanYears: row.optionalDouble(16),
            young: row.optionalDouble(17),
            broodsPerYear: row.optionalDouble(18),
            gestationDays: row.optionalDouble(19),
            incubationDays: row.optionalDouble(20),
            maturityDays: row.optionalDouble(21),
            groupSize: row.optionalDouble(22),
            homeRangeSquareKilometers: row.optionalDouble(23),
            birth: row.text(24).flatMap(BirthMode.init(rawValue:)),
            depthRange: row.optionalDouble(26).map { deep in min(row.optionalDouble(25) ?? 0, deep)...deep },
            danger: row.text(27).flatMap(Danger.init(rawValue:)),
            redListStatus: row.text(28).flatMap(RedListStatus.init(rawValue:)),
            weaningDays: row.optionalDouble(29),
            hibernates: row.optionalDouble(30).map { $0 > 0 },
            elevationRange: row.optionalDouble(32).map { high in min(row.optionalDouble(31) ?? 0, high)...high },
            openness: row.text(33).flatMap(HabitatOpenness.init(rawValue:)),
            nest: Nest(row.text(34)),
            socialSystem: row.text(35).flatMap(SocialSystem.init(rawValue:)),
            parentalCare: row.text(36).flatMap(ParentalCare.init(rawValue:)),
            lifeCycle: row.text(37).flatMap(LifeCycle.init(rawValue:)),
            larvalDiet: AnimalTraits.list(row.text(38)),
            developmentDays: row.optionalDouble(39),
            adultLifespanDays: row.optionalDouble(40),
            typicalLifespanYears: row.optionalDouble(41),
            habitatMoisture: row.text(42).flatMap(HabitatMoisture.init(rawValue:)),
            habitatLight: row.text(43).flatMap(HabitatLight.init(rawValue:)),
            sources: row.text(15)?.split(separator: ",").map(String.init) ?? []
        )
    }

    private static func region(_ row: Row) -> Region {
        Region(
            id: row.string(0),
            kind: Region.Kind(rawValue: row.string(1)) ?? .country,
            name: row.string(2),
            isoCode: row.text(3),
            parentID: row.text(4),
            taxonCount: row.int(5)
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
