import Foundation
import Testing
@testable import AnimalGuide

@Suite("User profile")
struct UserProfileTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    private func day(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private func entry(_ id: Int, _ group: AnimalGroup, sightings: Int = 1) -> UserProfile.Entry {
        .init(taxonID: id, name: "Species \(id)", group: group, sightings: sightings)
    }

    private func make(_ entries: [UserProfile.Entry] = [], _ events: [UserProfile.Event] = [],
                         traits: [Int: AnimalTraits] = [:], now: Date? = nil) -> UserProfile {
        UserProfile(entries: entries, events: events, traits: traits, now: now ?? day(12, 1), calendar: calendar)
    }

    @Test("An empty list is data deficient")
    func empty() {
        let profile = make()
        #expect(profile.status == .dataDeficient)
        #expect(profile.scientificName == "Homo sapiens")
        #expect(profile.groups.isEmpty && profile.months.isEmpty && profile.migration == nil)
    }

    @Test("Half of the species make a favourite group")
    func favorite() {
        let birds = make([entry(1, .birds), entry(2, .birds), entry(3, .mammals), entry(4, .fungi)])
        #expect(birds.favorite == .birds)
        #expect(birds.groups.first?.percent == 50)
        #expect(birds.scientificName == "Homo observator avium")
        let mixed = make([entry(1, .birds), entry(2, .fish), entry(3, .mammals)])
        #expect(mixed.favorite == nil)
        #expect(mixed.scientificName == "Homo observator naturae")
    }

    @Test("Days without a sighting threaten the observer")
    func status() {
        let events = [UserProfile.Event(date: day(3, 1))]
        #expect(make([], events, now: day(3, 1)).daysSinceLastSighting == 0)
        #expect(make([], events, now: day(3, 10)).status == .leastConcern)
        #expect(make([], events, now: day(5, 1)).status == .vulnerable)
        #expect(make([], events, now: day(12, 1)).status == .criticallyEndangered)
    }

    @Test("Habits come from the days out")
    func habits() {
        // Five Saturdays in August 2026, and one Wednesday with three species.
        var events = [1, 8, 15, 22, 29].map { UserProfile.Event(date: day(8, $0), taxonID: 1) }
        events += [1, 2, 3].map { UserProfile.Event(date: day(10, 7), taxonID: $0) }
        let profile = make([entry(1, .birds, sightings: 6), entry(2, .birds), entry(3, .birds)], events)
        #expect(profile.rhythm == .weekends)
        #expect(profile.busiestWeekday == 7)
        #expect(profile.months[7] == 9)
        #expect(profile.months[9] == 5)
        #expect(profile.months[0] == 0)
        #expect(profile.bestDay?.date == day(10, 7))
        #expect(profile.bestDay?.species == 3)
        #expect(profile.longestBreak == 39)
        #expect(profile.mostSeen?.sightings == 6)
    }

    @Test("The time of day needs a few timed sightings")
    func activity() {
        let nights = [22 * 60, 23 * 60, 60, 6 * 60, 12 * 60].map { UserProfile.Event(date: day(8, 1), minute: $0) }
        #expect(make([], nights).activity == .night)
        #expect(make([], Array(nights.prefix(4))).activity == nil)
    }

    @Test("Places give the home range and migration")
    func places() throws {
        let berlin = GeoPoint(latitude: 52.52, longitude: 13.40)
        let nairobi = GeoPoint(latitude: -1.29, longitude: 36.82)
        let profile = make([], [.init(country: "DE", point: berlin), .init(country: "KE", point: nairobi),
                                   .init(country: "KE", point: nairobi)])
        #expect(profile.countries == ["KE", "DE"])
        #expect(profile.points.count == 2)
        #expect(profile.migration == .partial)
        let distance = try #require(profile.homeRangeKilometers)
        #expect((6200...6500).contains(distance))
    }

    @Test("The largest and smallest animals come from their weights")
    func weights() {
        var elephant = AnimalTraits()
        elephant.massGrams = 4_000_000
        elephant.redListStatus = .endangered
        var wren = AnimalTraits()
        wren.massGrams = 9
        let profile = make([entry(1, .mammals), entry(2, .birds)], traits: [1: elephant, 2: wren])
        #expect(profile.largest?.name == "Species 1")
        #expect(profile.smallest?.name == "Species 2")
        #expect(profile.threatenedCount == 1)
    }
}
