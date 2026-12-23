import Foundation
import SwiftData

/// An entry on the user's lifetime list: one record per taxon. Marking an animal as
/// seen records nothing else; dated and located sightings are optional and added separately.
///
/// The list syncs through iCloud (CloudKit), which allows no unique constraints and needs
/// a default for every attribute and optional relationships. Two devices can therefore
/// both add the same animal; `ModelContext.mergeDuplicateRecords()` folds such copies together.
@Model
final class SeenAnimal {
    var taxonID: Int = 0
    var scientificName: String = ""
    var commonName: String?
    var groupRawValue: String = ""
    /// When the animal was put on the list. Only used for ordering, never
    /// shown as a sighting date.
    var seenAt: Date = Date.now
    @Relationship(deleteRule: .cascade, inverse: \Sighting.animal)
    var sightings: [Sighting]? = []

    init(animal: Animal, seenAt: Date = .now) {
        self.taxonID = animal.id
        self.scientificName = animal.scientificName
        self.commonName = animal.commonName
        self.groupRawValue = animal.group.rawValue
        self.seenAt = seenAt
    }

    /// Restores a record from an exported life list.
    init(taxonID: Int, scientificName: String, commonName: String?, groupRawValue: String, seenAt: Date) {
        self.taxonID = taxonID
        self.scientificName = scientificName
        self.commonName = commonName
        self.groupRawValue = groupRawValue
        self.seenAt = seenAt
    }

    var group: AnimalGroup { AnimalGroup(iconicGroup: groupRawValue) }
    /// The recorded sightings (CloudKit needs the relationship to be optional).
    var allSightings: [Sighting] { sightings ?? [] }
    var displayName: String { commonName ?? scientificName }

    /// Newest first; sightings without a date go last, in the order they were added.
    var sortedSightings: [Sighting] {
        allSightings.sorted { lhs, rhs in
            switch (lhs.date, rhs.date) {
            case let (l?, r?): l == r ? (lhs.minuteOfDay ?? -1) > (rhs.minuteOfDay ?? -1) : l > r
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): lhs.createdAt > rhs.createdAt
            }
        }
    }

    var earliestSightingDate: Date? { allSightings.compactMap(\.date).min() }

    /// The first sighting's date, or when the animal was put on the list.
    var firstSeen: Date { earliestSightingDate ?? seenAt }

    /// When the animal was put on the list or last given a new sighting.
    var lastAdded: Date { max(seenAt, allSightings.map(\.createdAt).max() ?? seenAt) }

    /// Short line for the life list, e.g. "🇰🇪🇹🇿 · 12 Mar 2026 · 3 sightings".
    var sightingSummary: String? {
        let sightings = allSightings
        guard !sightings.isEmpty else { return nil }
        var parts: [String] = []
        if sightings.count == 1, let place = sightings[0].placeDescription {
            parts.append([sightings[0].flag, place].compactMap { $0 }.joined(separator: " "))
        } else {
            var flags: [String] = []
            for flag in sortedSightings.compactMap(\.flag) where !flags.contains(flag) { flags.append(flag) }
            if !flags.isEmpty { parts.append(flags.joined()) }
        }
        if let latest = sightings.compactMap(\.date).max() {
            parts.append(latest.formatted(.dateTime.day().month().year()))
        }
        if sightings.count > 1 {
            parts.append(String(localized: "\(sightings.count) sightings"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One encounter with an animal on the life list. Every detail is optional.
@Model
final class Sighting {
    /// Optional so stores and CloudKit records from before full backups can still open.
    var backupID: UUID?
    /// Explicitly queued for identification. A nil animal link can also occur during sync.
    var needsIdentification = false
    /// The day, at midnight.
    var date: Date?
    /// The time on the clock at the sighting's place, in minutes since midnight; nil when unknown.
    /// Apart from `date`, so a sighting from a trip keeps its time back home.
    var minuteOfDay: Int?
    /// ISO 3166-1 alpha-2 country code.
    var countryCode: String?
    /// Free-text place, e.g. "Masai Mara".
    var location: String?
    /// GPS position of the sighting (WGS 84), picked on a map or from the device.
    var latitude: Double?
    var longitude: Double?
    var createdAt: Date = Date.now
    /// Free text, e.g. "Two cubs crossing the road at dawn".
    var notes: String?
    var animal: SeenAnimal?
    @Relationship(deleteRule: .cascade, inverse: \SightingPhoto.sighting)
    var photos: [SightingPhoto]? = []

    /// Whether this build records times. iCloud's production database refuses records with a field
    /// it doesn't know, so TestFlight builds leave the time out until the field is deployed there
    /// (see README → Sighting times).
    static let savesTime = Bundle.main.object(forInfoDictionaryKey: "SightingTime") as? String == "enabled"

    init(date: Date? = nil, countryCode: String? = nil, location: String? = nil,
         latitude: Double? = nil, longitude: Double? = nil) {
        self.backupID = UUID()
        self.date = date
        self.countryCode = countryCode
        self.location = location
        self.latitude = latitude
        self.longitude = longitude
        self.createdAt = .now
    }

    /// "7:45 AM"
    var timeDescription: String? { minuteOfDay.map(ClockTime.formatted) }

    var countryName: String? {
        countryCode.map { Locale.current.localizedString(forRegionCode: $0) ?? $0 }
    }

    var flag: String? { countryCode.flatMap(Region.flag(forISOCode:)) }

    /// Photos in the order they were added (CloudKit needs the relationship to be optional).
    var sortedPhotos: [SightingPhoto] { (photos ?? []).sorted { $0.createdAt < $1.createdAt } }

    var trimmedNotes: String? {
        let text = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// "Masai Mara, Kenya", "Kenya" or "Masai Mara".
    var placeDescription: String? {
        let parts = [location, countryName].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Times of day as minutes since midnight.
enum ClockTime {
    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The first time in a text, as camera metadata and observation exports write it:
    /// "2026:08:03 07:45:10", "07:45 PM", "Sat May 25 2019 10:31:41 GMT-0400".
    static func minutes(in text: String) -> Int? {
        guard let match = text.firstMatch(of: /(?:^|[^0-9:])([0-9]{1,2}):([0-9]{2})(?::[0-9]{2})?(?![0-9:])(?:\.[0-9]+)?(?:\s*([AaPp])\.?[Mm])?/),
              var hour = Int(match.1), let minute = Int(match.2), minute < 60 else { return nil }
        if let half = match.3?.lowercased() {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "p" ? 12 : 0)
        }
        return hour < 24 ? hour * 60 + minute : nil
    }

    static func formatted(_ minutes: Int) -> String {
        date(minutes).formatted(date: .omitted, time: .shortened)
    }

    /// That time today, for time pickers.
    static func date(_ minutes: Int, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: .now) ?? .now
    }
}

/// A photo the user took of a sighting. The full image is stored outside the database
/// (and synced as a CloudKit asset); a small thumbnail is kept inline for lists.
@Model
final class SightingPhoto {
    @Attribute(.externalStorage) var imageData: Data?
    var thumbnailData: Data?
    var createdAt: Date = Date.now
    var sighting: Sighting?

    init(imageData: Data?, thumbnailData: Data?) {
        self.imageData = imageData
        self.thumbnailData = thumbnailData
        self.createdAt = .now
    }
}

extension SeenAnimal {
    /// The user's own photos of the animal, newest sighting first.
    var allPhotos: [SightingPhoto] { sortedSightings.flatMap(\.sortedPhotos) }

    /// The first of `allPhotos`, without sorting every sighting's photos (list rows).
    var firstPhoto: SightingPhoto? {
        for sighting in sortedSightings {
            if let photo = (sighting.photos ?? []).min(by: { $0.createdAt < $1.createdAt }) { return photo }
        }
        return nil
    }
}

extension ModelContext {
    /// Adds the animal to the life list, or removes it (with all its
    /// sightings) if it is already there.
    func toggleSeen(_ animal: Animal) {
        if let existing = seenRecord(for: animal) {
            delete(existing)
        } else {
            insert(SeenAnimal(animal: animal))
        }
        try? save()
    }

    /// Records a sighting, putting the animal on the life list if needed.
    func insertSighting(_ sighting: Sighting, for animal: Animal) throws {
        let record: SeenAnimal
        if let existing = try fetchSeenRecord(for: animal) {
            record = existing
        } else {
            record = SeenAnimal(animal: animal)
            insert(record)
        }
        if sighting.modelContext == nil { insert(sighting) }
        sighting.animal = record
        sighting.needsIdentification = false
    }

    /// Commit a sighting and its photo changes together. Keep the previous store state on failure.
    func saveSightingChanges(_ changes: () throws -> Void) throws {
        do {
            try changes()
            try save()
        } catch {
            rollback()
            throw error
        }
    }

    func seenRecord(for animal: Animal) -> SeenAnimal? {
        try? fetchSeenRecord(for: animal)
    }

    private func fetchSeenRecord(for animal: Animal) throws -> SeenAnimal? {
        let id = animal.id
        var descriptor = FetchDescriptor<SeenAnimal>(predicate: #Predicate { $0.taxonID == id },
                                                     sortBy: [SortDescriptor(\.seenAt)])
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    /// Folds records of the same animal into the earliest one, moving their sightings
    /// over. Such duplicates appear when two devices mark the same animal before syncing.
    /// Returns whether anything was merged.
    @discardableResult
    func mergeDuplicateRecords() -> Bool {
        guard let records = try? fetch(FetchDescriptor<SeenAnimal>(sortBy: [SortDescriptor(\.seenAt)])) else {
            return false
        }
        var kept: [Int: SeenAnimal] = [:]
        var duplicates: [SeenAnimal] = []
        for record in records {
            guard let keeper = kept[record.taxonID] else {
                kept[record.taxonID] = record
                continue
            }
            for sighting in record.allSightings {
                sighting.animal = keeper
            }
            if keeper.commonName == nil { keeper.commonName = record.commonName }
            duplicates.append(record)
        }
        guard !duplicates.isEmpty else { return false }
        // Move the sightings first and save, so the cascade on delete can't take them along.
        try? save()
        for record in duplicates { delete(record) }
        try? save()
        return true
    }
}
