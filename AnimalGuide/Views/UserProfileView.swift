import MapKit
import SwiftData
import SwiftUI

/// Opens the profile from the life list.
struct UserProfileRoute: Hashable {}

/// The user as a species: an animal page about their own sightings.
struct UserProfileView: View {
    @Environment(\.catalogLibraries) private var libraries
    @Query private var records: [SeenAnimal]
    @Query private var sightings: [Sighting]
    @AppStorage("profileName") private var name = ""
    @State private var profile: UserProfile?
    @State private var photos: [SightingPhoto] = []
    @State private var isEditingName = false
    @State private var draftName = ""

    /// Humans are mammals, so the page has their colour.
    private let color = AnimalGroup.mammals.color

    private struct Trigger: Equatable {
        let records: Int
        let sightings: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProfileHero(photos: photos, symbol: profile?.favorite?.symbol ?? "binoculars.fill", color: color)
                if let profile {
                    VStack(alignment: .leading, spacing: 16) {
                        header(profile)
                        ProfileFacts(profile: profile, color: color)
                        if !profile.points.isEmpty {
                            ProfileMapCard(points: profile.points, color: color)
                        }
                        if !profile.countries.isEmpty {
                            distribution(profile.countries)
                        }
                        about(profile)
                        taxonomy(profile)
                    }
                    .padding(.horizontal)
                    // A readable width in the middle of a wide window.
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit Name", systemImage: "pencil") {
                    draftName = name
                    isEditingName = true
                }
            }
        }
        .alert("Your Name", isPresented: $isEditingName) {
            TextField("Your Name", text: $draftName)
                .textContentType(.name)
            Button("Save") { name = draftName.trimmingCharacters(in: .whitespacesAndNewlines) }
            Button("Cancel", role: .cancel) {}
        }
        .hidesTabBar()
        .task(id: Trigger(records: records.count, sightings: sightings.count)) { await load() }
    }

    private func load() async {
        photos = Array(sightings.filter { $0.photos?.isEmpty == false }
            .sorted { ($0.date ?? $0.createdAt) > ($1.date ?? $1.createdAt) }
            .prefix(ProfileHero.limit)
            .flatMap(\.sortedPhotos)
            .prefix(ProfileHero.limit))
        let entries = records.map {
            UserProfile.Entry(taxonID: $0.taxonID, name: $0.displayName, group: $0.group,
                              sightings: $0.allSightings.count)
        }
        let events = sightings.map {
            UserProfile.Event(date: $0.date, minute: $0.minuteOfDay, taxonID: $0.animal?.taxonID, country: $0.countryCode,
                              point: $0.point, photos: $0.photos?.count ?? 0)
        }
        var traits: [Int: AnimalTraits] = [:]
        if let animals = libraries[.animals] {
            await animals.load() // not open yet when the app started on the plant side
            let ids = entries.filter { $0.group.kingdom == .animals }.map(\.taxonID)
            traits = (try? await animals.traits(for: ids)) ?? [:]
        }
        let loaded = await Task.detached { [traits] in
            UserProfile(entries: entries, events: events, traits: traits)
        }.value
        if !Task.isCancelled { profile = loaded }
    }

    // MARK: Sections

    private func header(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(AnimalGroup.mammals.title, systemImage: "figure.hiking")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
            Text(name.isEmpty ? String(localized: "You") : name)
                .font(.largeTitle.bold())
            Text(verbatim: profile.scientificName)
                .font(.title3)
                .italic()
                .foregroundStyle(.secondary)
            if let first = profile.firstDay {
                Text("Observed since \(first.formatted(.dateTime.year().month(.wide)))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func distribution(_ countries: [String]) -> some View {
        DisclosureGroup {
            FlowLayout(spacing: 6) {
                ForEach(countries, id: \.self) { code in
                    Text(verbatim: "\(Region.flag(forISOCode: code) ?? "") "
                         + (Locale.current.localizedString(forRegionCode: code) ?? code))
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.fill.tertiary, in: .capsule)
                }
            }
            .padding(.top, 8)
        } label: {
            Text("Found in \(countries.count) countries")
        }
    }

    private func about(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About").font(.title2.bold())
            Text(ProfileText.about(profile))
                .textSelection(.enabled)
        }
    }

    private func taxonomy(_ profile: UserProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Taxonomy").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                taxonomyRow("Phylum", "Chordata")
                taxonomyRow("Class", "Mammalia")
                taxonomyRow("Order", "Primates")
                taxonomyRow("Family", "Hominidae")
                taxonomyRow("Genus", "Homo")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: .rect(cornerRadius: 16))
        }
    }

    private func taxonomyRow(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: value)
        }
    }
}

/// The user's latest photos to swipe through, like the photos of an animal.
private struct ProfileHero: View {
    static let limit = 12

    let photos: [SightingPhoto]
    let symbol: String
    let color: Color
    @State private var selection = 0
    @State private var isShowingPhoto = false
    @State private var width: CGFloat = 0

    var body: some View {
        Group {
            if photos.isEmpty {
                Rectangle()
                    .fill(color.gradient.opacity(0.35))
                    .overlay {
                        Image(systemName: symbol)
                            .font(.system(size: 90))
                            .foregroundStyle(color)
                    }
                    .accessibilityHidden(true)
            } else {
                TabView(selection: $selection) {
                    ForEach(Array(photos.enumerated()), id: \.element.persistentModelID) { index, photo in
                        SightingPhotoImage(photo: photo, maxPixelSize: 1400).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .contentShape(.rect)
                .onTapGesture { isShowingPhoto = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text("Shows the photo full screen"))
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(height: WideLayout.heroHeight(width: width))
        .clipped()
        .padding(.top, max(0, AnimalDetailView.statusBarInset - 10))
        .fullScreenCover(isPresented: $isShowingPhoto) {
            SightingPhotoViewer(photos: photos, startIndex: min(selection, photos.count - 1))
        }
    }
}

/// The facts below the name, in the grid of the animal pages.
private struct ProfileFacts: View {
    let profile: UserProfile
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FactView(title: "Red List of Observers", systemImage: "leaf", color: color) {
                RedListBadge(status: profile.status)
                Text(ProfileText.status(profile))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                GridItem(.flexible(), spacing: 12, alignment: .topLeading)],
                      alignment: .leading, spacing: 12) {
                counts
                habits
            }
            if !profile.groups.isEmpty {
                FactView(title: "Prey", systemImage: "eye", color: color) {
                    ShareBar(shares: profile.groups.map {
                        .init(id: $0.group.rawValue, title: $0.group.title, color: $0.group.color, percent: $0.percent)
                    })
                    .padding(.top, 2)
                    Text("Hunted with eyes and camera only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !profile.months.isEmpty {
                FactView(title: "When to See", systemImage: "calendar", color: color) {
                    MonthStrip(values: profile.months, color: color)
                        .padding(.top, 2)
                }
            }
            let notes = ProfileText.notes(profile)
            if !notes.isEmpty {
                FactView(title: "Did You Know?", systemImage: "lightbulb", color: color) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(notes, id: \.self) { note in
                            Text(note).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private var counts: some View {
        FactView(title: "Size", systemImage: "ruler", color: color) {
            Text(profile.sizeClass.title)
            Text("\(profile.speciesCount) species").foregroundStyle(.secondary)
        }
        FactView(title: "Sightings", systemImage: "binoculars", color: color) {
            Text(profile.sightingCount, format: .number)
        }
        if profile.photoCount > 0 {
            FactView(title: "Collects", systemImage: "camera", color: color) {
                Text("\(profile.photoCount) photos")
            }
        }
        if !profile.habitats.isEmpty {
            FactView(title: "Habitat", systemImage: "mountain.2", color: color) {
                Text(profile.habitats.map(\.title).formatted(.list(type: .and)))
            }
        }
        if let migration = profile.migration {
            FactView(title: "Migration", systemImage: "arrow.triangle.swap", color: color) {
                Text(ProfileText.migration(migration))
                Text("\(profile.countries.count) countries").foregroundStyle(.secondary)
            }
        }
        if let distance = profile.homeRangeKilometers {
            FactView(title: "Home Range", systemImage: "map", color: color) {
                Text("\(ProfileText.kilometers(distance)) across")
            }
        }
    }

    @ViewBuilder
    private var habits: some View {
        if let activity = profile.activity {
            FactView(title: "Time of Day", systemImage: activity.symbol, color: color) {
                Text(activity.title)
            }
        }
        if let rhythm = profile.rhythm {
            FactView(title: "Active", systemImage: "clock", color: color) {
                Text(ProfileText.rhythm(rhythm))
                if let weekday = profile.busiestWeekday {
                    Text("Most often on \(Calendar.current.standaloneWeekdaySymbols[weekday - 1])")
                        .foregroundStyle(.secondary)
                }
            }
        }
        if let days = profile.longestBreak, days >= 14 {
            FactView(title: "Hibernation", systemImage: "zzz", color: color) {
                Text("Up to \(AnimalTraitsSection.formatDuration(days: Double(days)))")
                Text("without a sighting").foregroundStyle(.secondary)
            }
        }
        if let best = profile.bestDay {
            FactView(title: "Best Day", systemImage: "trophy", color: color) {
                Text("\(best.species) species")
                Text(best.date.formatted(.dateTime.day().month().year())).foregroundStyle(.secondary)
            }
        }
    }
}

/// The sentences of the profile page.
@MainActor
private enum ProfileText {
    static func status(_ profile: UserProfile) -> String {
        switch profile.daysSinceLastSighting {
        case nil: String(localized: "Record sightings with a date to find out more.")
        case 0?: String(localized: "Seen outdoors today.")
        case let days?: String(localized: "Last seen outdoors \(days) days ago.")
        }
    }

    static func migration(_ migration: Migration) -> String {
        switch migration {
        case .sedentary: migration.title
        case .partial: String(localized: "Crosses borders now and then")
        case .migratory: String(localized: "Long-distance migrant")
        }
    }

    static func rhythm(_ rhythm: UserProfile.Rhythm) -> String {
        switch rhythm {
        case .weekends: String(localized: "On weekends")
        case .weekdays: String(localized: "On weekdays")
        case .anyDay: String(localized: "On any day of the week")
        }
    }

    static func kilometers(_ value: Double) -> String {
        Measurement(value: value, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.significantDigits(1...2))))
    }

    static func notes(_ profile: UserProfile) -> [String] {
        var notes: [String] = []
        if let (name, count) = profile.mostSeen {
            notes.append(String(localized: "Keeps coming back to one species: \(name), with \(count) sightings."))
        }
        if let largest = profile.largest, let smallest = profile.smallest {
            notes.append(String(localized: "Largest animal seen: \(largest.name) (\(AnimalTraitsSection.formatMass(largest.grams))). Smallest: \(smallest.name) (\(AnimalTraitsSection.formatMass(smallest.grams)))."))
        }
        if profile.threatenedCount > 0 {
            notes.append(String(localized: "Has met \(profile.threatenedCount) threatened species."))
        }
        if profile.dangerousCount > 0 {
            notes.append(String(localized: "Survived \(profile.dangerousCount) species that sting, bite or are poisonous."))
        }
        return notes
    }

    /// A few sentences in the tone of a field guide.
    static func about(_ profile: UserProfile) -> String {
        guard profile.speciesCount > 0 else {
            return String(localized: "Little is known about this species. It has not been seen watching animals or plants yet.")
        }
        var sentences: [String] = []
        if let favorite = profile.favorite {
            sentences.append(String(localized: "A specialist, drawn to one group above all: \(favorite.title)."))
        } else {
            sentences.append(String(localized: "A generalist that stops for anything that crawls, flies or grows."))
        }
        switch profile.rhythm {
        case .weekends?: sentences.append(String(localized: "Spends the week in its burrow and comes out on weekends."))
        case .weekdays?: sentences.append(String(localized: "Slips out during the week, when the trails are quiet."))
        case .anyDay?: sentences.append(String(localized: "Can turn up outdoors on any day of the week."))
        case nil: break
        }
        switch profile.activity {
        case .twilight?: sentences.append(String(localized: "Stirs at dawn and dusk, when others are still asleep or already home."))
        case .night?: sentences.append(String(localized: "Nocturnal, and usually noticed by the beam of its flashlight."))
        case .day?, nil: break
        }
        switch profile.migration {
        case .sedentary?: sentences.append(String(localized: "It is loyal to its home country."))
        case .partial?: sentences.append(String(localized: "It leaves its home range now and then to look for new species."))
        case .migratory?: sentences.append(String(localized: "It covers long distances to find new species."))
        case nil: break
        }
        if profile.sightingCount >= UserProfile.minimumForHabits {
            sentences.append(profile.photographedShare >= 0.5
                ? String(localized: "It is easily recognized by the camera in front of its face.")
                : String(localized: "It would rather watch than take photos."))
        }
        sentences.append(String(localized: "Harmless when approached slowly, and easily distracted by rustling leaves."))
        return sentences.joined(separator: " ")
    }
}

/// The places of the user's sightings, in place and full screen.
private struct ProfileMapCard: View {
    let points: [GeoPoint]
    let color: Color
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Range Map").font(.title2.bold())
            map(.zoom)
                .frame(height: 240)
                .clipShape(.rect(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    Button {
                        isExpanded = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.footnote.weight(.semibold))
                            .padding(8)
                            .glassEffect(.regular, in: .circle)
                            .padding(8)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show range map")
                }
            Text("Where you recorded sightings with a location.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fullScreenCover(isPresented: $isExpanded) {
            NavigationStack {
                map(.all)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("Range Map")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { isExpanded = false }
                        }
                    }
            }
        }
    }

    private func map(_ modes: MapInteractionModes) -> some View {
        Map(initialPosition: Self.position(of: points), interactionModes: modes) {
            // Imported lists can have thousands of places.
            ForEach(points.prefix(500), id: \.self) { point in
                Annotation("", coordinate: point.coordinate) {
                    Circle()
                        .fill(color)
                        .strokeBorder(.white, lineWidth: 1.5)
                        .frame(width: 12, height: 12)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
    }

    /// One place alone would zoom in to street level.
    private static func position(of points: [GeoPoint]) -> MapCameraPosition {
        guard points.count == 1, let point = points.first else { return .automatic }
        return .region(MKCoordinateRegion(center: point.coordinate,
                                          span: MKCoordinateSpan(latitudeDelta: 2, longitudeDelta: 2)))
    }
}
