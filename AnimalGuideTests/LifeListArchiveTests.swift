import Foundation
import SwiftData
import Testing
@testable import AnimalGuide

@Suite("Life list export and import")
@MainActor
struct LifeListArchiveTests {
    private let lionID = 41964
    private let heronID = 4954

    private func record(_ context: ModelContext, _ taxonID: Int, _ name: String, group: AnimalGroup = .mammals,
                        common: String? = nil, seenAt: Date) -> SeenAnimal {
        let record = SeenAnimal(taxonID: taxonID, scientificName: name, commonName: common,
                                groupRawValue: group.rawValue, seenAt: seenAt)
        context.insert(record)
        return record
    }

    @discardableResult
    private func sighting(_ context: ModelContext, for record: SeenAnimal?, date: Date? = nil,
                          country: String? = nil, location: String? = nil, notes: String? = nil,
                          createdAt: Date, photos: [[UInt8]] = []) -> Sighting {
        let sighting = Sighting(date: date, countryCode: country, location: location)
        sighting.createdAt = createdAt
        sighting.notes = notes
        context.insert(sighting)
        if let record { sighting.animal = record } else { sighting.needsIdentification = true }
        for (index, bytes) in photos.enumerated() {
            let photo = SightingPhoto(imageData: Data(bytes), thumbnailData: Data(bytes.prefix(1)))
            photo.createdAt = createdAt.addingTimeInterval(TimeInterval(index))
            context.insert(photo)
            photo.sighting = sighting
        }
        return sighting
    }

    private func tag(_ context: ModelContext, _ name: String, wishlist: Bool = false, createdAt: Date,
                     members: [(Int, String, Date)]) -> AnimalTag {
        let tag = AnimalTag(name: name, symbol: "star.fill", color: .yellow, isWishlist: wishlist)
        tag.createdAt = createdAt
        context.insert(tag)
        for (id, name, addedAt) in members {
            let membership = TagMembership(taxonID: id, scientificName: name, commonName: nil,
                                           groupRawValue: AnimalGroup.mammals.rawValue, addedAt: addedAt)
            context.insert(membership)
            membership.tag = tag
        }
        return tag
    }

    private func export(_ context: ModelContext) throws -> LifeListArchive {
        let records = try context.fetch(FetchDescriptor<SeenAnimal>())
        let tags = try context.fetch(FetchDescriptor<AnimalTag>())
        let drafts = try context.fetch(FetchDescriptor<Sighting>(predicate: #Predicate { $0.needsIdentification }))
        return LifeListArchive(records: records, tags: tags, unidentified: drafts)
    }

    private func roundTrip(_ archive: LifeListArchive) throws -> LifeListArchive {
        try LifeListArchive.decode(archive.encoded())
    }

    private func records(_ context: ModelContext) throws -> [Int: SeenAnimal] {
        Dictionary(try context.fetch(FetchDescriptor<SeenAnimal>()).map { ($0.taxonID, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    // MARK: Export and import

    @Test("Everything survives export and import into an empty life list")
    func roundTripIntoEmptyList() throws {
        let source = try makeLifeListContext()
        let lion = record(source, lionID, "Panthera leo", common: "Lion", seenAt: date(0))
        _ = record(source, heronID, "Ardea cinerea", group: .birds, seenAt: date(5))
        sighting(source, for: lion, date: date(100), country: "KE", location: "Masai Mara",
                 notes: "Two cubs", createdAt: date(200), photos: [[1, 2, 3], [4, 5]])
        sighting(source, for: lion, createdAt: date(300))
        sighting(source, for: nil, notes: "Which bird?", createdAt: date(400), photos: [[9]])
        _ = tag(source, "Big Five", createdAt: date(1), members: [(lionID, "Panthera leo", date(2))])
        _ = tag(source, "Wishlist", wishlist: true, createdAt: date(0),
                members: [(heronID, "Ardea cinerea", date(3)), (43694, "Loxodonta africana", date(4))])
        try source.save()

        let archive = try roundTrip(export(source))
        #expect(archive.format == LifeListArchive.formatName)
        #expect(archive.version == LifeListArchive.currentVersion)
        // Oldest first, as the records were added.
        #expect(archive.animals.map(\.taxonID) == [lionID, heronID])
        #expect(archive.tags?.map(\.name) == ["Wishlist", "Big Five"])
        // Tag members oldest first.
        #expect(archive.tags?.first?.animals.map(\.taxonID) == [heronID, 43694])

        let target = try makeLifeListContext()
        let result = try target.importLifeList(archive)
        #expect(result.newAnimals == 2)
        #expect(result.newSightings == 3)
        #expect(result.newTaggedAnimals == 3)

        let imported = try records(target)
        let importedLion = try #require(imported[lionID])
        #expect(importedLion.commonName == "Lion")
        #expect(importedLion.seenAt == date(0))
        #expect(importedLion.group == .mammals)
        #expect(imported[heronID]?.group == .birds)
        let sightings = importedLion.sortedSightings
        #expect(sightings.count == 2)
        let dated = sightings[0]
        #expect(dated.date == date(100))
        #expect(dated.countryCode == "KE" && dated.location == "Masai Mara" && dated.notes == "Two cubs")
        #expect(dated.createdAt == date(200))
        #expect(dated.sortedPhotos.map(\.imageData) == [Data([1, 2, 3]), Data([4, 5])])
        #expect(dated.sortedPhotos.map(\.thumbnailData) == [Data([1]), Data([4])])
        #expect(sightings[1].date == nil && sightings[1].createdAt == date(300))

        let drafts = try target.fetch(FetchDescriptor<Sighting>(predicate: #Predicate { $0.needsIdentification }))
        #expect(drafts.count == 1)
        #expect(drafts.first?.animal == nil && drafts.first?.notes == "Which bird?")
        #expect(drafts.first?.sortedPhotos.map(\.imageData) == [Data([9])])

        let tags = try target.fetch(FetchDescriptor<AnimalTag>(sortBy: [SortDescriptor(\.createdAt)]))
        #expect(tags.map(\.name) == ["Wishlist", "Big Five"])
        #expect(tags.map(\.isWishlist) == [true, false])
        #expect(tags[0].taxonIDs == [heronID, 43694])
        #expect(tags[1].taxonIDs == [lionID])
    }

    @Test("Importing the same file twice adds nothing the second time")
    func importIsIdempotent() throws {
        let source = try makeLifeListContext()
        let lion = record(source, lionID, "Panthera leo", seenAt: date(0))
        sighting(source, for: lion, date: date(100), createdAt: date(200), photos: [[1]])
        sighting(source, for: nil, createdAt: date(300), photos: [[2]])
        _ = tag(source, "Big Five", createdAt: date(1), members: [(lionID, "Panthera leo", date(2))])
        try source.save()
        let archive = try roundTrip(export(source))

        let target = try makeLifeListContext()
        _ = try target.importLifeList(archive)
        let again = try target.importLifeList(archive)
        #expect(again.newAnimals == 0 && again.newSightings == 0 && again.newTaggedAnimals == 0)
        #expect(try target.fetchCount(FetchDescriptor<SeenAnimal>()) == 1)
        #expect(try target.fetchCount(FetchDescriptor<Sighting>()) == 2)
        #expect(try target.fetchCount(FetchDescriptor<SightingPhoto>()) == 2)
        #expect(try target.fetchCount(FetchDescriptor<AnimalTag>()) == 1)
        #expect(try target.fetchCount(FetchDescriptor<TagMembership>()) == 1)
    }

    @Test("Merging into a list: existing records keep the earliest date and gain only new sightings and photos")
    func mergeIntoExistingList() throws {
        let target = try makeLifeListContext()
        let lion = record(target, lionID, "Panthera leo", seenAt: date(50))
        let shared = sighting(target, for: lion, date: date(100), createdAt: date(200), photos: [[1]])
        try target.save()

        // The other device: the same sighting with one more photo, and a new sighting.
        var archive = LifeListArchive(records: [])
        var sharedEntry = LifeListArchive.SightingEntry(shared)
        sharedEntry.photos = [LifeListArchive.PhotoEntry(imageData: Data([1]), thumbnailData: nil, createdAt: date(1)),
                              LifeListArchive.PhotoEntry(imageData: Data([2]), thumbnailData: nil, createdAt: date(2))]
        let newEntry = LifeListArchive.SightingEntry(backupID: UUID(), date: date(500), countryCode: "TZ",
                                                     location: nil, latitude: nil, longitude: nil,
                                                     createdAt: date(600), notes: nil)
        archive.animals = [LifeListArchive.Entry(taxonID: lionID, scientificName: "Panthera leo", commonName: nil,
                                                 group: AnimalGroup.mammals.rawValue, seenAt: date(10),
                                                 sightings: [sharedEntry, newEntry])]

        let result = try target.importLifeList(roundTrip(archive))
        #expect(result.newAnimals == 0)
        #expect(result.newSightings == 1)
        let merged = try #require(try records(target)[lionID])
        #expect(merged.seenAt == date(10))
        #expect(merged.allSightings.count == 2)
        #expect(Set(shared.sortedPhotos.compactMap(\.imageData)) == [Data([1]), Data([2])])
        #expect(shared.sortedPhotos.count == 2)
        #expect(merged.sortedSightings.first?.countryCode == "TZ")
    }

    @Test("A later import never moves the added date forward")
    func keepsEarlierSeenAt() throws {
        let target = try makeLifeListContext()
        _ = record(target, lionID, "Panthera leo", seenAt: date(10))
        try target.save()
        var archive = LifeListArchive(records: [])
        archive.animals = [LifeListArchive.Entry(taxonID: lionID, scientificName: "Panthera leo", commonName: nil,
                                                 group: "Mammalia", seenAt: date(99), sightings: [])]
        _ = try target.importLifeList(archive)
        #expect(try records(target)[lionID]?.seenAt == date(10))
    }

    @Test("Sightings from old exports without IDs match by their details and creation second")
    func legacySightingsMatchByDetails() throws {
        let target = try makeLifeListContext()
        let lion = record(target, lionID, "Panthera leo", seenAt: date(0))
        let first = sighting(target, for: lion, date: date(100), location: "Serengeti", createdAt: date(200))
        let second = sighting(target, for: lion, date: date(100), location: "Serengeti", createdAt: date(300))
        first.backupID = nil
        second.backupID = nil
        try target.save()

        func legacy(_ createdAt: Date) -> LifeListArchive.SightingEntry {
            var entry = LifeListArchive.SightingEntry(backupID: UUID(), date: date(100), countryCode: nil,
                                                      location: "Serengeti", latitude: nil, longitude: nil,
                                                      createdAt: createdAt, notes: nil)
            entry.backupID = nil
            return entry
        }
        var archive = LifeListArchive(records: [])
        // Two identical-looking sightings told apart by when they were created, and a third one.
        archive.animals = [LifeListArchive.Entry(taxonID: lionID, scientificName: "Panthera leo", commonName: nil,
                                                 group: "Mammalia", seenAt: date(0),
                                                 sightings: [legacy(date(300)), legacy(date(200)), legacy(date(400))])]
        let result = try target.importLifeList(roundTrip(archive))
        #expect(result.newSightings == 1)
        #expect(lion.allSightings.count == 3)
    }

    @Test("A sighting without an ID adopts the archive's ID when the details match")
    func legacySightingAdoptsBackupID() throws {
        let target = try makeLifeListContext()
        let lion = record(target, lionID, "Panthera leo", seenAt: date(0))
        let old = sighting(target, for: lion, date: date(100), country: "KE", createdAt: date(200))
        old.backupID = nil
        try target.save()

        let id = UUID()
        var archive = LifeListArchive(records: [])
        archive.animals = [LifeListArchive.Entry(
            taxonID: lionID, scientificName: "Panthera leo", commonName: nil, group: "Mammalia", seenAt: date(0),
            sightings: [LifeListArchive.SightingEntry(backupID: id, date: date(100), countryCode: "KE", location: nil,
                                                      latitude: nil, longitude: nil, createdAt: date(200),
                                                      notes: nil)])]
        let result = try target.importLifeList(archive)
        #expect(result.newSightings == 0)
        #expect(old.backupID == id)
    }

    @Test("A sighting identified on another device leaves the unidentified queue")
    func draftIdentifiedElsewhere() throws {
        let target = try makeLifeListContext()
        let draft = sighting(target, for: nil, notes: "big cat", createdAt: date(200), photos: [[7]])
        try target.save()
        let id = try #require(draft.backupID)

        var entry = LifeListArchive.SightingEntry(draft)
        entry.backupID = id
        var archive = LifeListArchive(records: [])
        archive.animals = [LifeListArchive.Entry(taxonID: lionID, scientificName: "Panthera leo", commonName: "Lion",
                                                 group: "Mammalia", seenAt: date(0), sightings: [entry])]
        let result = try target.importLifeList(roundTrip(archive))
        #expect(result.newAnimals == 1)
        #expect(result.newSightings == 0)
        #expect(!draft.needsIdentification)
        #expect(draft.animal?.taxonID == lionID)
        #expect(draft.sortedPhotos.count == 1)
        #expect(try target.fetchCount(FetchDescriptor<Sighting>()) == 1)
    }

    @Test("An unidentified sighting already identified here is not queued again")
    func unidentifiedAlreadyIdentified() throws {
        let target = try makeLifeListContext()
        let lion = record(target, lionID, "Panthera leo", seenAt: date(0))
        let identified = sighting(target, for: lion, createdAt: date(200))
        try target.save()

        var archive = LifeListArchive(records: [])
        archive.unidentifiedSightings = [LifeListArchive.SightingEntry(identified)]
        let result = try target.importLifeList(roundTrip(archive))
        #expect(result.newSightings == 0)
        #expect(try target.fetchCount(FetchDescriptor<Sighting>()) == 1)
        #expect(!identified.needsIdentification)
    }

    @Test("Tags merge by name, the wishlist into the wishlist; only new animals are added")
    func tagsMerge() throws {
        let target = try makeLifeListContext()
        let wishlist = tag(target, "Wunschliste", wishlist: true, createdAt: date(0),
                           members: [(heronID, "Ardea cinerea", date(1))])
        let bigFive = tag(target, "Big Five", createdAt: date(2), members: [(lionID, "Panthera leo", date(3))])
        try target.save()

        func entry(_ name: String, wishlist: Bool = false, _ ids: [Int]) -> LifeListArchive.TagEntry {
            LifeListArchive.TagEntry(name: name, symbol: "tag.fill", color: "green", isWishlist: wishlist,
                                     createdAt: date(10),
                                     animals: ids.map { LifeListArchive.TaggedAnimal(
                                         taxonID: $0, scientificName: "S \($0)", commonName: nil,
                                         group: "Mammalia", addedAt: date(11)) })
        }
        var archive = LifeListArchive(records: [])
        archive.tags = [entry("Wishlist", wishlist: true, [heronID, 43694]),
                        entry("Big Five", [lionID, 1]),
                        entry("Seen with Anna", [heronID])]
        let result = try target.importLifeList(roundTrip(archive))
        #expect(result.newTaggedAnimals == 3)
        let tags = try target.fetch(FetchDescriptor<AnimalTag>(sortBy: [SortDescriptor(\.createdAt)]))
        #expect(tags.map(\.name) == ["Wunschliste", "Big Five", "Seen with Anna"])
        #expect(wishlist.taxonIDs == [heronID, 43694])
        #expect(bigFive.taxonIDs == [lionID, 1])
        #expect(tags[2].color == .green && tags[2].createdAt == date(10))
    }

    // MARK: Reading files

    @Test("Files that are not a life list are rejected")
    func rejectsOtherFiles() throws {
        #expect(throws: LifeListArchive.ImportError.self) { try LifeListArchive.decode(Data("{}".utf8)) }
        #expect(throws: LifeListArchive.ImportError.self) { try LifeListArchive.decode(Data("not json".utf8)) }

        var object = try #require(try JSONSerialization.jsonObject(
            with: LifeListArchive(records: []).encoded()) as? [String: Any])
        object["format"] = "something-else"
        let otherFormat = try JSONSerialization.data(withJSONObject: object)
        let notAList = #expect(throws: LifeListArchive.ImportError.self) { try LifeListArchive.decode(otherFormat) }
        #expect(notAList.map { if case .notALifeList = $0 { true } else { false } } == true)

        object["format"] = LifeListArchive.formatName
        object["version"] = LifeListArchive.currentVersion + 1
        let newer = try JSONSerialization.data(withJSONObject: object)
        let tooNew = #expect(throws: LifeListArchive.ImportError.self) { try LifeListArchive.decode(newer) }
        #expect(tooNew.map { if case .newerVersion = $0 { true } else { false } } == true)
    }

    @Test("Version 1 files without tags, photos or unidentified sightings still import")
    func readsOldFiles() throws {
        let json = """
        {"format": "animal-guide-life-list", "version": 1, "exportedAt": "2025-01-01T10:00:00Z",
         "animals": [{"taxonID": 41964, "scientificName": "Panthera leo", "group": "Mammalia",
                      "seenAt": "2024-06-01T08:00:00Z",
                      "sightings": [{"date": "2024-06-01T08:00:00Z", "countryCode": "KE"}]}]}
        """
        let archive = try LifeListArchive.decode(Data(json.utf8))
        #expect(archive.tags == nil && archive.unidentifiedSightings == nil)
        let target = try makeLifeListContext()
        let result = try target.importLifeList(archive)
        #expect(result.newAnimals == 1 && result.newSightings == 1)
        let lion = try #require(try records(target)[lionID])
        #expect(lion.allSightings.first?.countryCode == "KE")
    }
}

@Suite("Life list maintenance")
@MainActor
struct LifeListMaintenanceTests {
    private let lion = makeAnimal(41964, "Panthera leo")

    @Test("Records of one animal added on two devices fold into the earliest, keeping every sighting")
    func mergeDuplicateRecords() throws {
        let context = try makeLifeListContext()
        let early = SeenAnimal(taxonID: 41964, scientificName: "Panthera leo", commonName: nil,
                               groupRawValue: "Mammalia", seenAt: date(1))
        let late = SeenAnimal(taxonID: 41964, scientificName: "Panthera leo", commonName: "Lion",
                              groupRawValue: "Mammalia", seenAt: date(9))
        let other = SeenAnimal(taxonID: 4954, scientificName: "Ardea cinerea", commonName: nil,
                               groupRawValue: "Aves", seenAt: date(5))
        [early, late, other].forEach(context.insert)
        for (record, created) in [(early, 10), (late, 20), (late, 30)] {
            let sighting = Sighting()
            sighting.createdAt = date(created)
            context.insert(sighting)
            sighting.animal = record
        }
        try context.save()

        #expect(context.mergeDuplicateRecords())
        let records = try context.fetch(FetchDescriptor<SeenAnimal>(sortBy: [SortDescriptor(\.seenAt)]))
        #expect(records.map(\.taxonID) == [41964, 4954])
        let kept = records[0]
        #expect(kept.seenAt == date(1))
        #expect(kept.commonName == "Lion")
        #expect(kept.allSightings.count == 3)
        #expect(try context.fetchCount(FetchDescriptor<Sighting>()) == 3)
        #expect(!context.mergeDuplicateRecords())
    }

    @Test("Wishlists made on two devices fold into the oldest; animals listed twice are removed")
    func mergeDuplicateTags() throws {
        let context = try makeLifeListContext()
        func tag(_ name: String, wishlist: Bool, createdAt: Int, members: [(Int, Int)]) -> AnimalTag {
            let tag = AnimalTag(name: name, symbol: "star.fill", color: .yellow, isWishlist: wishlist)
            tag.createdAt = date(createdAt)
            context.insert(tag)
            for (id, added) in members {
                let membership = TagMembership(taxonID: id, scientificName: "S", commonName: nil,
                                               groupRawValue: "Mammalia", addedAt: date(added))
                context.insert(membership)
                membership.tag = tag
            }
            return tag
        }
        let older = tag("Wishlist", wishlist: true, createdAt: 1, members: [(1, 1), (2, 2)])
        _ = tag("Wishlist", wishlist: true, createdAt: 5, members: [(2, 6), (3, 7)])
        let other = tag("Big Five", wishlist: false, createdAt: 3, members: [(4, 3), (4, 4)])
        try context.save()

        #expect(context.mergeDuplicateTags())
        let tags = try context.fetch(FetchDescriptor<AnimalTag>(sortBy: [SortDescriptor(\.createdAt)]))
        #expect(tags.count == 2)
        #expect(tags.first === older)
        #expect(older.allMemberships.map(\.taxonID).sorted() == [1, 2, 3])
        // The earlier of the two memberships stays.
        #expect(older.allMemberships.first { $0.taxonID == 2 }?.addedAt == date(2))
        #expect(other.allMemberships.count == 1)
        #expect(!context.mergeDuplicateTags())
    }

    @Test("Recording a sighting puts the animal on the list once and takes it out of the queue")
    func insertSighting() throws {
        let context = try makeLifeListContext()
        let first = Sighting(date: date(1))
        try context.insertSighting(first, for: lion)
        let draft = Sighting()
        draft.needsIdentification = true
        context.insert(draft)
        try context.insertSighting(draft, for: lion)
        try context.save()

        let records = try context.fetch(FetchDescriptor<SeenAnimal>())
        #expect(records.count == 1)
        #expect(records.first?.allSightings.count == 2)
        #expect(!draft.needsIdentification)
        #expect(context.seenRecord(for: lion) === records.first)
    }

    @Test("Toggling seen adds the animal, and removes it with its sightings")
    func toggleSeen() throws {
        let context = try makeLifeListContext()
        context.toggleSeen(lion)
        let record = try #require(context.seenRecord(for: lion))
        #expect(record.commonName == nil && record.scientificName == "Panthera leo")
        try context.insertSighting(Sighting(), for: lion)
        try context.save()
        context.toggleSeen(lion)
        #expect(context.seenRecord(for: lion) == nil)
        #expect(try context.fetchCount(FetchDescriptor<Sighting>()) == 0)
    }

    @Test("The wishlist is created once")
    func wishlist() throws {
        let context = try makeLifeListContext()
        let wishlist = context.wishlist()
        #expect(wishlist.isWishlist)
        #expect(context.wishlist() === wishlist)
        context.toggle(lion, in: wishlist)
        #expect(wishlist.contains(lion.id))
        context.toggle(lion, in: wishlist)
        #expect(!wishlist.contains(lion.id))
    }
}
