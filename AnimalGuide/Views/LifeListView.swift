import SwiftUI
import SwiftData

/// The user's single lifetime list of every animal marked as seen.
struct LifeListView: View {
    enum SortOrder: String, SortOption {
        case recent, added, name, taxonomy, country, location
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: String(localized: "Recently Seen")
            case .added: String(localized: "Last Added")
            case .name: String(localized: "Name")
            case .taxonomy: String(localized: "Taxonomy")
            case .country: String(localized: "Country")
            case .location: String(localized: "Location")
            }
        }
    }

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Environment(\.kingdom) private var kingdom
    @Environment(LifeListNavigator.self) private var navigator: LifeListNavigator?
    @Query(sort: \SeenAnimal.seenAt, order: .reverse) private var allRecords: [SeenAnimal]
    /// The life list of the side the switch shows (animals, or plants and fungi).
    private var records: [SeenAnimal] { allRecords.filter { $0.group.kingdom == kingdom } }
    @Query(filter: #Predicate<Sighting> { $0.needsIdentification })
    private var unidentifiedSightings: [Sighting]
    @State private var searchText = ""
    @State private var path = NavigationPath()
    @State private var filters = LifeListFilters()
    @AppStorage("lifeListSort") private var sortOrder = SortOrder.recent
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.standard
    @State private var pendingDeletion: [SeenAnimal] = []
    private enum Sheet: String, Identifiable {
        case filters, sighting
        var id: String { rawValue }
    }

    @State private var sheet: Sheet?
    @State private var filterCatalog: LifeListFilterCatalog?
    @State private var pinnedRange: LifeListRangeResult?
    @Query(sort: \AnimalTag.createdAt) private var tags: [AnimalTag]
    /// Search keys and name order, made once per change of the list instead of per keystroke.
    @State private var index = LifeListIndex()

    /// The wishlist first, then the other tags in the order they were made.
    private var sortedTags: [AnimalTag] {
        Array(tags.filter(\.isWishlist).prefix(1)) + tags.filter { !$0.isWishlist }
    }

    private func clearFilters() {
        withAnimation { filters = LifeListFilters() }
    }

    private var activeFilters: [ActiveFilter] {
        var active: [ActiveFilter] = []
        if let country = filters.location.country {
            active.append(ActiveFilter(id: "country", title: Locale.current.localizedString(forRegionCode: country) ?? country, symbol: "flag") {
                filters.location.country = nil
            })
        }
        if let point = filters.location.point {
            active.append(ActiveFilter(id: "pin", title: point.formatted, symbol: "mappin.and.ellipse") {
                filters.location.point = nil
            })
        }
        if let group = filters.group {
            active.append(ActiveFilter(id: "group", title: group.title, symbol: group.symbol, color: group.color) {
                filters.selectGroup(nil)
            })
        }
        func appendRank(_ rank: TaxonRank, name: String?, remove: @escaping () -> Void) {
            guard let name else { return }
            active.append(ActiveFilter(id: rank.rawValue, title: library.higherTaxon(rank, name)?.displayName ?? name,
                                       symbol: "list.bullet.indent", remove: remove))
        }
        appendRank(.className, name: filters.className) { filters.selectClass(nil) }
        appendRank(.order, name: filters.order) { filters.selectOrder(nil) }
        appendRank(.family, name: filters.family) { filters.family = nil }
        active += ActiveFilter.traits($filters.traits)
        if let tag = tags.first(where: { $0.persistentModelID == filters.tagID }) {
            active.append(.tag(tag) { filters.tagID = nil })
        }
        return active
    }

    private func candidates(tagsByTaxon: [Int: [AnimalTag]]) -> [LifeListFilterItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = query.isEmpty ? nil : CatalogIndex.queryWords(query)
        let keys = words == nil ? [:] : index.searchKeys
        return records.compactMap { record in
            // The same fields as the search in Explore: names, family and order.
            if let words, !CatalogIndex.matches(keys[record.persistentModelID] ?? [], words, vocabulary: index.vocabulary) { return nil }
            let tags = tagsByTaxon[record.taxonID] ?? []
            return LifeListFilterItem(record: record, tagIDs: tags.isEmpty ? [] : Set(tags.map(\.persistentModelID)))
        }
    }

    /// `firstSeen` walks an animal's sightings: worked out once per redraw for the sort and
    /// the month sections, not once per comparison.
    private func sortedRecords(_ records: [SeenAnimal], firstSeen: [PersistentIdentifier: Date]) -> [SeenAnimal] {
        switch sortOrder {
        case .recent:
            return records.sorted {
                (firstSeen[$0.persistentModelID] ?? $0.seenAt) > (firstSeen[$1.persistentModelID] ?? $1.seenAt)
            }
        case .added:
            return records.sorted { $0.lastAdded > $1.lastAdded }
        case .name, .taxonomy, .country, .location:
            let ranks = index.nameRanks
            return records.sorted {
                (ranks[$0.persistentModelID] ?? .max) < (ranks[$1.persistentModelID] ?? .max)
            }
        }
    }

    /// An animal to open from elsewhere: a sighting just added from photo identification.
    private func openPendingAnimal() {
        guard let pending = navigator?.pending, pending.kingdom == kingdom else { return }
        navigator?.pending = nil
        var path = NavigationPath()
        path.append(pending.taxonID)
        self.path = path
    }

    var body: some View {
        NavigationStack(path: $path) {
            let _ = index.update(records: records, catalog: filterCatalog)
            let tagsByTaxon = tags.byTaxon()
            let items = candidates(tagsByTaxon: tagsByTaxon)
            let filtered = items.filter {
                filters.matches($0, catalog: filterCatalog, pinnedRange: pinnedRange)
            }.map(\.record)
            let firstSeen = sortOrder == .recent
                ? Dictionary(filtered.map { ($0.persistentModelID, $0.firstSeen) }, uniquingKeysWith: { first, _ in first })
                : [:]
            let visible = sortedRecords(filtered, firstSeen: firstSeen)
            let taxonomy = sortOrder == .taxonomy ? TaxonomySection.sections(visible) {
                filterCatalog?.taxonomy(for: $0) ?? AnimalTaxonomy(group: $0.group)
            } : nil
            let listSections = taxonomy == nil ? sections(visible, firstSeen: firstSeen) : []
            let ordered = taxonomy?.flatMap(\.items) ?? listSections.flatMap(\.records)
            let sequence = AnimalSequence(taxonIDs: ordered.map(\.taxonID))
            List {
                if searchText.isEmpty {
                    Section {
                        KingdomPicker()
                    }
                    .listSectionSpacing(8)
                }
                if !records.isEmpty {
                    Section {
                        LifeListSummary(records: records)
                    }
                }
                if searchText.isEmpty && !unidentifiedSightings.isEmpty {
                    Section {
                        NavigationLink {
                            UnidentifiedSightingsView()
                        } label: {
                            LabeledContent {
                                Text(unidentifiedSightings.count.formatted())
                            } label: {
                                Label("Unidentified Sightings", systemImage: "binoculars")
                            }
                        }
                    }
                }
                if searchText.isEmpty {
                    Section {
                        TagsOverview(tags: sortedTags)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                if records.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing Seen Yet", systemImage: "binoculars")
                    } description: {
                        Text(kingdom.key("Mark animals as seen in Explore and they will appear on your lifetime list.",
                                         "Mark plants as seen in Explore and they will appear on your lifetime list."))
                    }
                    .listRowBackground(Color.clear)
                } else if !activeFilters.isEmpty {
                    Section {
                        ActiveFiltersRow(filters: activeFilters, clearAll: clearFilters)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                if let taxonomy {
                    TaxonomyListSections(sections: taxonomy) {
                        recordRows($0, tagsByTaxon: tagsByTaxon, sequence: sequence)
                    }
                } else {
                    ForEach(listSections) { section in
                        Section {
                            recordRows(section.records, tagsByTaxon: tagsByTaxon, sequence: sequence)
                        } header: {
                            if let title = section.title {
                                HStack {
                                    Text(title)
                                    if sortOrder == .recent {
                                        Spacer()
                                        Text("\(section.records.count) new").monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .overlay {
                if let point = filters.location.point, pinnedRange?.point != point {
                    ProgressView()
                } else if !records.isEmpty && visible.isEmpty {
                    if !filters.isEmpty {
                        ContentUnavailableView {
                            Label(kingdom.key("No Animals", "No Plants"), systemImage: kingdom == .plants ? "leaf" : "pawprint")
                        } description: {
                            Text(kingdom.key("No animals match the current filters.", "No plants match the current filters."))
                        } actions: {
                            Button("Clear All Filters", action: clearFilters)
                        }
                    } else if !searchText.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    }
                }
            }
            .alert("Remove from your life list?",
                   isPresented: Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } })) {
                Button("Remove", role: .destructive) { delete(pendingDeletion) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its recorded sightings will be deleted too.")
            }
            .sheet(item: $sheet) { destination in
                switch destination {
                case .filters:
                    LifeListFilterSheet(filters: $filters, catalog: $filterCatalog, pinnedRange: $pinnedRange,
                                        items: items, tags: sortedTags)
                case .sighting:
                    SightingEditorView()
                }
            }
            #if SCREENSHOTS
            .task {
                guard ScreenshotMode.showsFilters else { return }
                filters.selectGroup(.mammals)
                try? await Task.sleep(for: .seconds(3))
                sheet = .filters
            }
            #endif
            .searchable(text: $searchText, prompt: "Search your life list")
            .scrollsToTopOnReselect(path: $path)
            .navigationTitle("Life List")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: records.map(\.taxonID).sorted()) {
                let ids = records.map(\.taxonID)
                async let taxonomy = library.taxonomy(for: ids)
                async let traits = library.traits(for: ids)
                async let countries = library.rangeCountries(for: ids)
                let loadedTaxonomy = (try? await taxonomy) ?? [:]
                let loadedTraits = (try? await traits) ?? [:]
                let loadedCountries = (try? await countries) ?? [:]
                if !Task.isCancelled {
                    filterCatalog = LifeListFilterCatalog(taxonomyByID: loadedTaxonomy, traitsByID: loadedTraits,
                                                          countriesByID: loadedCountries)
                }
            }
            .task(id: filters.location.point.map { RangeRequest(point: $0, ids: Set(records.map(\.taxonID))) }) {
                pinnedRange = nil
                guard let point = filters.location.point else { return }
                let ids = try? await library.taxa(at: point, among: Set(records.map(\.taxonID)),
                                                  tolerance: AnimalFinderView.locationTolerance)
                if !Task.isCancelled {
                    pinnedRange = LifeListRangeResult(point: point, taxonIDs: ids)
                }
            }
            .onChange(of: Set(tags.map(\.persistentModelID))) { _, ids in
                if let selected = filters.tagID, !ids.contains(selected) { filters.tagID = nil }
            }
            .task(id: navigator?.pending) { openPendingAnimal() }
            .navigationDestination(for: Int.self) { taxonID in
                AnimalLoaderView(taxonID: taxonID)
            }
            .navigationDestination(for: AnimalTag.self) { tag in
                TagDetailView(tag: tag)
            }
            .navigationDestination(for: UserProfileRoute.self) { _ in
                UserProfileView()
            }
            .regionDestinations() // related and similar animals from animal pages
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Profile", systemImage: "person.crop.circle") { path.append(UserProfileRoute()) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ListLayoutButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SortMenu(selection: $sortOrder)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    FilterButton(isFiltering: !filters.isEmpty) { sheet = .filters }
                }
            }
        }
        .providesCardGrid(path: $path)
    }
}

private extension LifeListView {
    struct RangeRequest: Hashable {
        let point: GeoPoint
        let ids: Set<Int>
    }

    struct SightingLocation: Hashable {
        var country: String? = nil
        var place: String? = nil

        var title: String {
            let parts = [country, place].compactMap { $0 }
            return parts.isEmpty ? String(localized: "Unknown location") : parts.joined(separator: " – ")
        }

        static func forAnimal(_ animal: SeenAnimal, countryOnly: Bool) -> Self {
            var newest: (sighting: Sighting, location: Self)?
            for sighting in animal.allSightings {
                let name = sighting.location?.trimmingCharacters(in: .whitespacesAndNewlines)
                let place = name.flatMap { $0.isEmpty ? nil : $0 } ?? sighting.point?.formatted
                let location = Self(country: sighting.countryName, place: countryOnly ? nil : place)
                guard location.country != nil || location.place != nil else { continue }
                if let previous = newest?.sighting {
                    let date = sighting.date ?? .distantPast
                    let previousDate = previous.date ?? .distantPast
                    guard (date, sighting.createdAt) > (previousDate, previous.createdAt) else { continue }
                }
                newest = (sighting, location)
            }
            return newest?.location ?? Self()
        }

        static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
            if let left = lhs.country, let right = rhs.country, left != right {
                return ascending(left, right)
            }
            if (lhs.country == nil) != (rhs.country == nil) { return lhs.country != nil }
            switch (lhs.place, rhs.place) {
            case let (left?, right?): return ascending(left, right)
            case (_?, nil): return true
            default: return false
            }
        }

        private static func ascending(_ left: String, _ right: String) -> Bool {
            let comparison = left.localizedStandardCompare(right)
            return comparison == .orderedSame ? left < right : comparison == .orderedAscending
        }
    }

    struct RecordSection: Identifiable {
        enum ID: Hashable { case all, month(String), location(SightingLocation) }
        let id: ID
        var records: [SeenAnimal]

        var title: String? {
            switch id {
            case .all: nil
            case .month(let month): month
            case .location(let location): location.title
            }
        }
    }

    func sections(_ records: [SeenAnimal], firstSeen: [PersistentIdentifier: Date]) -> [RecordSection] {
        switch sortOrder {
        case .recent:
            var sections: [RecordSection] = []
            var currentMonth: DateComponents?
            for record in records {
                let date = firstSeen[record.persistentModelID] ?? record.firstSeen
                let month = Calendar.current.dateComponents([.year, .month], from: date)
                if month == currentMonth, !sections.isEmpty {
                    sections[sections.count - 1].records.append(record)
                } else {
                    // Formatting is slow: once per month, not per animal.
                    currentMonth = month
                    let id = RecordSection.ID.month(date.formatted(.dateTime.month(.wide).year()))
                    sections.append(RecordSection(id: id, records: [record]))
                }
            }
            return sections
        case .country, .location:
            let groups = Dictionary(grouping: records) {
                SightingLocation.forAnimal($0, countryOnly: sortOrder == .country)
            }
            return groups.keys.sorted(by: SightingLocation.precedes).map {
                RecordSection(id: .location($0), records: groups[$0, default: []])
            }
        case .added, .name, .taxonomy:
            return [RecordSection(id: .all, records: records)]
        }
    }

    func recordRows(_ records: [SeenAnimal], tagsByTaxon: [Int: [AnimalTag]],
                    sequence: AnimalSequence) -> some View {
        AdaptiveRows(items: records, usesGrid: layout == .cards, onDelete: { offsets in
            remove(offsets.map { records[$0] })
        }) { record in
            card(record, tags: tagsByTaxon[record.taxonID] ?? [])
                .opensInStack(AnimalPage(sequence: sequence, taxonID: record.taxonID))
                .contextMenu {
                    StopSoundMenuButton(taxonID: record.taxonID)
                    Button("Remove", systemImage: "trash", role: .destructive) { remove([record]) }
                }
        } row: { record in
            let page = AnimalPage(sequence: sequence, taxonID: record.taxonID)
            let recordTags = tagsByTaxon[record.taxonID] ?? []
            if layout == .cards {
                card(record, tags: recordTags)
                    .animalCardRow(value: page)
            } else {
                NavigationLink(value: page) {
                    LifeListRow(record: record, tags: recordTags)
                }
            }
        }
    }

    func card(_ record: SeenAnimal, tags: [AnimalTag]) -> some View {
        AnimalCard(taxonID: record.taxonID, group: record.group, title: record.displayName,
                   subtitle: record.commonName != nil ? record.scientificName : nil,
                   isSeen: true, ownPhoto: record.firstPhoto, stopsSoundOnLongPress: true) {
            LifeListRowDetails(record: record, tags: tags)
        }
    }

    /// Asks first when recorded sightings would be deleted too.
    func remove(_ records: [SeenAnimal]) {
        if records.contains(where: { !$0.allSightings.isEmpty }) {
            pendingDeletion = records
        } else {
            delete(records)
        }
    }

    func delete(_ records: [SeenAnimal]) {
        withAnimation {
            for record in records { modelContext.delete(record) }
            try? modelContext.save()
        }
    }
}

private struct LifeListSummary: View {
    let records: [SeenAnimal]
    @Environment(\.kingdom) private var kingdom

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(records.count)")
                .font(.largeTitle.bold())
                .contentTransition(.numericText())
            (records.count == 1 ? Text(kingdom.key("animal seen", "plant seen"))
                                : Text(kingdom.key("animals seen", "plants seen")))
                .foregroundStyle(.secondary)
            Spacer()
            if let first = records.compactMap(\.earliestSightingDate).min() {
                Text("since \(first.formatted(.dateTime.year().month()))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.default, value: records.count)
    }
}

private struct LifeListRow: View {
    let record: SeenAnimal
    var tags: [AnimalTag] = []

    var body: some View {
        HStack(spacing: 12) {
            // The user's own photo of the animal, if there is one.
            Group {
                if let photo = record.firstPhoto {
                    SightingPhotoThumbnail(photo: photo, size: 56, cornerRadius: 12)
                } else {
                    TaxonPhotoView(taxonID: record.taxonID, group: record.group, style: .thumbnail)
                        .frame(width: 56, height: 56)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                ListSoundButton(taxonID: record.taxonID, stopsOnLongPress: true).offset(x: 4, y: 4)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayName)
                    .font(.headline)
                    .lineLimit(2)
                if record.commonName != nil {
                    Text(record.scientificName)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                LifeListRowDetails(record: record, tags: tags)
            }
        }
        .padding(.vertical, 2)
    }
}

/// The sighting summary and tags under a life list entry's names.
private struct LifeListRowDetails: View {
    let record: SeenAnimal
    let tags: [AnimalTag]

    var body: some View {
        if let summary = record.sightingSummary {
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        TagBadges(tags: tags)
    }
}

/// Search keys and the order by name of the life list's animals. Rebuilt only when the
/// animals, their names or their taxonomy change, not on every redraw (each keystroke).
@MainActor
private final class LifeListIndex {
    private struct Entry: Equatable {
        let id: PersistentIdentifier
        let name: String
        let scientificName: String
    }

    private var entries: [Entry] = []
    private var hasTaxonomy = false
    private(set) var searchKeys: [PersistentIdentifier: [UInt8]] = [:]
    /// The words of the names, for telling compounds apart (see `CatalogIndex.matches`).
    private(set) var vocabulary: Set<[UInt8]> = []
    private(set) var nameRanks: [PersistentIdentifier: Int] = [:]

    func update(records: [SeenAnimal], catalog: LifeListFilterCatalog?) {
        let current = records.map { Entry(id: $0.persistentModelID, name: $0.displayName, scientificName: $0.scientificName) }
        guard current != entries || hasTaxonomy != (catalog != nil) else { return }
        entries = current
        hasTaxonomy = catalog != nil
        var keys: [PersistentIdentifier: [UInt8]] = [:]
        for record in records {
            let taxonomy = catalog?.taxonomyByID[record.taxonID]
            let text = [record.displayName, record.scientificName, taxonomy?.family, taxonomy?.order]
                .compactMap { $0 }.joined(separator: " ")
            keys[record.persistentModelID] = CatalogIndex.folded(text)
        }
        searchKeys = keys
        vocabulary = CatalogIndex.vocabulary(keys.values)
        let byName = records.sorted {
            let comparison = $0.displayName.localizedStandardCompare($1.displayName)
            return comparison == .orderedSame ? $0.taxonID < $1.taxonID : comparison == .orderedAscending
        }
        nameRanks = Dictionary(byName.enumerated().map { ($1.persistentModelID, $0) },
                               uniquingKeysWith: { first, _ in first })
    }
}
