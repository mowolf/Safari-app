import CoreLocation
import Foundation

/// The user described like an animal of the catalog: what they look for, where they roam and
/// when they are active, worked out from the life list (animals, plants and fungi together).
struct UserProfile: Sendable {
    /// A species on the life list.
    struct Entry: Sendable {
        let taxonID: Int
        let name: String
        let group: AnimalGroup
        let sightings: Int
    }

    /// A recorded sighting.
    struct Event: Sendable {
        var date: Date?
        /// Minutes since midnight.
        var minute: Int?
        var taxonID: Int?
        var country: String?
        var point: GeoPoint?
        var photos = 0
    }

    struct GroupShare: Hashable, Sendable {
        let group: AnimalGroup
        let count: Int
        let percent: Int
    }

    enum Rhythm: Sendable { case weekends, weekdays, anyDay }

    private(set) var speciesCount = 0
    private(set) var sightingCount = 0
    private(set) var photoCount = 0
    /// Share of the sightings with a photo, 0–1.
    private(set) var photographedShare = 0.0
    /// Most species first.
    private(set) var groups: [GroupShare] = []
    /// The group at least half of the species belong to.
    private(set) var favorite: AnimalGroup?
    /// Where most of the seen animals live, the most common two.
    private(set) var habitats: [Habitat] = []
    /// ISO codes, most sightings first.
    private(set) var countries: [String] = []
    /// Places of the sightings, each about a kilometre apart.
    private(set) var points: [GeoPoint] = []
    /// The largest distance between two sightings.
    private(set) var homeRangeKilometers: Double?

    /// January first, 0–9 as a share of the busiest month. Empty without dates.
    private(set) var months: [Int] = []
    private(set) var rhythm: Rhythm?
    /// The time of day most sightings are from.
    private(set) var activity: Activity?
    /// 1 (Sunday) – 7, as in `Calendar`.
    private(set) var busiestWeekday: Int?
    private(set) var firstDay: Date?
    private(set) var daysSinceLastSighting: Int?
    /// Days between two sightings, at the longest.
    private(set) var longestBreak: Int?
    private(set) var bestDay: (date: Date, species: Int)?

    private(set) var mostSeen: (name: String, sightings: Int)?
    private(set) var largest: (name: String, grams: Double)?
    private(set) var smallest: (name: String, grams: Double)?
    private(set) var threatenedCount = 0
    private(set) var dangerousCount = 0

    /// Fewer dated sightings say little about habits.
    static let minimumForHabits = 5

    init(entries: [Entry], events: [Event], traits: [Int: AnimalTraits] = [:],
         now: Date = .now, calendar: Calendar = .current) {
        let entries = Array(Dictionary(entries.map { ($0.taxonID, $0) }, uniquingKeysWith: { first, _ in first }).values)
            .sorted { $0.taxonID < $1.taxonID }
        speciesCount = entries.count
        sightingCount = events.count
        photoCount = events.map(\.photos).reduce(0, +)
        if !events.isEmpty {
            photographedShare = Double(events.filter { $0.photos > 0 }.count) / Double(events.count)
        }
        describeSpecies(entries, traits: traits)
        describePlaces(events)
        describeDays(events, now: now, calendar: calendar)
    }

    private mutating func describeSpecies(_ entries: [Entry], traits: [Int: AnimalTraits]) {
        let counts = Dictionary(grouping: entries, by: \.group).mapValues(\.count)
        groups = AnimalGroup.allCases.compactMap { group in
            counts[group].map {
                GroupShare(group: group, count: $0,
                           percent: Int((Double($0) / Double(entries.count) * 100).rounded()))
            }
        }
        .sorted { $0.count > $1.count }
        if entries.count >= 3, let top = groups.first, top.count * 2 >= entries.count { favorite = top.group }

        if let top = entries.max(by: { $0.sightings < $1.sightings }), top.sightings > 1 {
            mostSeen = (top.name, top.sightings)
        }
        var habitatCounts: [Habitat: Int] = [:]
        var weighed: [(name: String, grams: Double)] = []
        for entry in entries {
            guard let traits = traits[entry.taxonID] else { continue }
            for habitat in Set(traits.habitats) { habitatCounts[habitat, default: 0] += 1 }
            if let grams = traits.massGrams, grams > 0 { weighed.append((entry.name, grams)) }
            if traits.redListStatus?.isThreatened == true { threatenedCount += 1 }
            if traits.danger != nil { dangerousCount += 1 }
        }
        habitats = Array(Habitat.allCases.filter { habitatCounts[$0, default: 0] >= 3 }
            .sorted { habitatCounts[$0, default: 0] > habitatCounts[$1, default: 0] }
            .prefix(2))
        if weighed.count > 1 {
            largest = weighed.max { $0.grams < $1.grams }
            smallest = weighed.min { $0.grams < $1.grams }
        }
    }

    private mutating func describePlaces(_ events: [Event]) {
        let counts = Dictionary(grouping: events.compactMap(\.country), by: { $0 }).mapValues(\.count)
        countries = counts.keys.sorted { (counts[$1]!, $0) < (counts[$0]!, $1) }

        points = Self.thinned(events.compactMap(\.point), step: 0.01)
        let locations = Self.thinned(points, step: 0.1)
            .map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        var widest = 0.0
        for (index, location) in locations.enumerated() {
            for other in locations.dropFirst(index + 1) { widest = max(widest, location.distance(from: other)) }
        }
        if widest >= 1000 { homeRangeKilometers = widest / 1000 }
    }

    /// By the clock: dawn and dusk are the two hours around 6 and 19 o'clock.
    static func activity(atMinute minute: Int) -> Activity {
        switch minute {
        case (5 * 60)..<(7 * 60), (18 * 60)..<(20 * 60): .twilight
        case (7 * 60)..<(18 * 60): .day
        default: .night
        }
    }

    /// One point per grid cell of `step` degrees.
    private static func thinned(_ points: [GeoPoint], step: Double) -> [GeoPoint] {
        var cells: Set<GeoPoint> = []
        return points.filter {
            cells.insert(GeoPoint(latitude: ($0.latitude / step).rounded(),
                                  longitude: ($0.longitude / step).rounded())).inserted
        }
    }

    private mutating func describeDays(_ events: [Event], now: Date, calendar: Calendar) {
        let dated = events.compactMap { event in event.date.map { (day: calendar.startOfDay(for: $0), event: event) } }
        let byDay = Dictionary(grouping: dated) { $0.day }
        let days = byDay.keys.sorted()
        guard let first = days.first, let last = days.last else { return }
        func distance(_ from: Date, _ to: Date) -> Int {
            calendar.dateComponents([.day], from: from, to: to).day ?? 0
        }
        firstDay = first
        daysSinceLastSighting = max(0, distance(last, calendar.startOfDay(for: now)))
        longestBreak = zip(days, days.dropFirst()).map { distance($0, $1) }.max()

        let species = byDay.mapValues { Set($0.compactMap { $0.event.taxonID }).count }
        if let best = days.max(by: { species[$0, default: 0] < species[$1, default: 0] }),
           species[best, default: 0] > 1 {
            bestDay = (best, species[best, default: 0])
        }

        let times = events.compactMap(\.minute)
        if times.count >= Self.minimumForHabits {
            let counts = Dictionary(grouping: times, by: Self.activity(atMinute:)).mapValues(\.count)
            activity = Activity.allCases.max { counts[$0, default: 0] < counts[$1, default: 0] }
        }
        guard dated.count >= Self.minimumForHabits else { return }
        var monthCounts = Array(repeating: 0, count: 12)
        var weekdayCounts: [Int: Int] = [:]
        for (day, _) in dated { monthCounts[calendar.component(.month, from: day) - 1] += 1 }
        // Days out, not sightings: one long list from a single Tuesday says nothing about Tuesdays.
        for day in days { weekdayCounts[calendar.component(.weekday, from: day), default: 0] += 1 }
        let peak = Double(monthCounts.max() ?? 1)
        months = monthCounts.map { $0 == 0 ? 0 : max(1, Int((Double($0) / peak * 9).rounded())) }

        guard days.count >= Self.minimumForHabits else { return }
        let weekend = Double(days.filter { calendar.isDateInWeekend($0) }.count) / Double(days.count)
        // Two days in seven are 29 %.
        rhythm = weekend >= 0.5 ? .weekends : weekend <= 0.15 ? .weekdays : .anyDay
        busiestWeekday = (1...7).max { weekdayCounts[$0, default: 0] < weekdayCounts[$1, default: 0] }
    }
}

// MARK: - Described like an animal

extension UserProfile {
    /// "Homo observator avium": the watcher of birds (Latin genitive of the favourite group).
    var scientificName: String {
        guard speciesCount > 0 else { return "Homo sapiens" }
        let watched = switch favorite {
        case .mammals: "mammalium"
        case .birds: "avium"
        case .reptiles: "reptilium"
        case .amphibians: "amphibiorum"
        case .fish: "piscium"
        case .insects: "insectorum"
        case .arachnids: "aranearum"
        case .molluscs: "molluscorum"
        case .other: "animalium"
        case .floweringPlants: "florum"
        case .conifers: "arborum"
        case .ferns: "filicum"
        case .mosses: "muscorum"
        case .fungi: "fungorum"
        case .lichens: "lichenum"
        case nil: "naturae"
        }
        return "Homo observator \(watched)"
    }

    /// How threatened the observer is: the longer without a sighting, the worse.
    var status: RedListStatus {
        switch daysSinceLastSighting {
        case nil: .dataDeficient
        case let days? where days <= 14: .leastConcern
        case let days? where days <= 45: .nearThreatened
        case let days? where days <= 90: .vulnerable
        case let days? where days <= 180: .endangered
        case let days? where days <= 365: .criticallyEndangered
        default: .extinctInTheWild
        }
    }

    /// Of the life list.
    var sizeClass: SizeClass { SizeClass.classify(Double(speciesCount), [10, 50, 250, 1000]) }

    /// By the number of countries with sightings.
    var migration: Migration? {
        switch countries.count {
        case 0: nil
        case 1: .sedentary
        case 2...4: .partial
        default: .migratory
        }
    }
}
