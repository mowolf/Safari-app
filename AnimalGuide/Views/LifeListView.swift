import SwiftUI
import SwiftData

/// The user's single lifetime list of every animal marked as seen.
struct LifeListView: View {
    enum SortOrder: String, SortOption {
        case recent, name, taxonomy, location
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: String(localized: "Recently Seen")
            case .name: String(localized: "Name")
            case .taxonomy: String(localized: "Taxonomy")
            case .location: String(localized: "Location")
            }
        }
    }

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SeenAnimal.seenAt, order: .reverse) private var records: [SeenAnimal]
    @Query(filter: #Predicate<Sighting> { $0.needsIdentification })
    private var unidentifiedSightings: [Sighting]
    @State private var searchText = ""
    @State private var groupFilter: AnimalGroup?
    @State private var tagFilter: AnimalTag?
    @AppStorage("lifeListSort") private var sortOrder = SortOrder.recent
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.list
    @State private var pendingDeletion: [SeenAnimal] = []
    @State private var isShowingFilters = false
    @State private var isAddingSighting = false
    @State private var taxonomyByID: [Int: AnimalTaxonomy] = [:]
    @Query(sort: \AnimalTag.createdAt) private var tags: [AnimalTag]

    /// The wishlist first, then the other tags in the order they were made.
    private var sortedTags: [AnimalTag] {
        Array(tags.filter(\.isWishlist).prefix(1)) + tags.filter { !$0.isWishlist }
    }

    /// The tag filter, unless its tag was deleted.
    private var activeTag: AnimalTag? { tagFilter.flatMap { $0.isDeleted ? nil : $0 } }
    private var isFiltering: Bool { groupFilter != nil || activeTag != nil }

    private func clearFilters() {
        withAnimation {
            groupFilter = nil
            tagFilter = nil
        }
    }

    private var visibleRecords: [SeenAnimal] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let tagged = tagFilter.flatMap { $0.isDeleted ? nil : $0.taxonIDs }
        let filtered = records.filter {
            (groupFilter == nil || $0.group == groupFilter)
                && (tagged?.contains($0.taxonID) ?? true)
                && (query.isEmpty
                    || $0.displayName.localizedStandardContains(query)
                    || $0.scientificName.localizedStandardContains(query))
        }
        switch sortOrder {
        case .recent:
            return filtered.sorted { $0.firstSeen > $1.firstSeen }
        case .name, .taxonomy, .location:
            return filtered.sorted {
                let comparison = $0.displayName.localizedStandardCompare($1.displayName)
                return comparison == .orderedSame ? $0.taxonID < $1.taxonID : comparison == .orderedAscending
            }
        }
    }

    var body: some View {
        NavigationStack {
            let visible = visibleRecords
            let tagsByTaxon = tags.byTaxon()
            let taxonomy = sortOrder == .taxonomy ? TaxonomySection.sections(visible) {
                taxonomyByID[$0.taxonID] ?? AnimalTaxonomy(group: $0.group)
            } : nil
            let listSections = taxonomy == nil ? sections(visible) : []
            let ordered = taxonomy?.flatMap(\.items) ?? listSections.flatMap(\.records)
            let sequence = AnimalSequence(taxonIDs: ordered.map(\.taxonID))
            List {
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
                    Section("Tags") {
                        TagsOverview(tags: sortedTags, seen: Set(records.map(\.taxonID)))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                if records.isEmpty {
                    ContentUnavailableView {
                        Label("Nothing Seen Yet", systemImage: "binoculars")
                    } description: {
                        Text("Mark animals as seen in Explore and they will appear on your lifetime list.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        VStack(spacing: 0) {
                            GroupFilterBar(selection: $groupFilter,
                                           counts: records.reduce(into: [:]) { $0[$1.group, default: 0] += 1 })
                            ActiveFiltersRow(filters: activeTag.map { tag in [ActiveFilter.tag(tag) { tagFilter = nil }] } ?? [],
                                             alwaysShowsClearAll: groupFilter != nil, clearAll: clearFilters)
                                .padding(.bottom, 2)
                        }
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
                if !records.isEmpty && visible.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            .alert("Remove from your life list?",
                   isPresented: Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } })) {
                Button("Remove", role: .destructive) { delete(pendingDeletion) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its recorded sightings will be deleted too.")
            }
            .sheet(isPresented: $isShowingFilters) {
                let seen = Set(records.map(\.taxonID))
                AnimalFilterSheet(groups: (counts: records.reduce(into: [:]) { $0[$1.group, default: 0] += 1 },
                                           selection: $groupFilter),
                                  tags: (tags: sortedTags.filter { !$0.taxonIDs.isDisjoint(with: seen) || $0 == tagFilter },
                                         counts: Dictionary(uniqueKeysWithValues: sortedTags.map {
                                             ($0.persistentModelID, $0.taxonIDs.intersection(seen).count)
                                         }),
                                         selection: $tagFilter),
                                  resultCount: visible.count,
                                  isFiltering: isFiltering,
                                  clearAll: clearFilters)
            }
            .searchable(text: $searchText, prompt: "Search your life list")
            .navigationTitle("Life List")
            .task(id: sortOrder == .taxonomy ? records.map(\.taxonID).sorted() : []) {
                guard sortOrder == .taxonomy else { return }
                let loaded = (try? await library.taxonomy(for: records.map(\.taxonID))) ?? [:]
                if !Task.isCancelled { taxonomyByID = loaded }
            }
            .sheet(isPresented: $isAddingSighting) {
                SightingEditorView()
            }
            .navigationDestination(for: Int.self) { taxonID in
                AnimalLoaderView(taxonID: taxonID)
            }
            .navigationDestination(for: AnimalTag.self) { tag in
                TagDetailView(tag: tag)
            }
            .regionDestinations() // related and similar animals from animal pages
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SettingsButton()
                }
                ToolbarItem(placement: .largeTitle) {
                    HStack(spacing: 12) {
                        Text("Life List")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        Button {
                            isAddingSighting = true
                        } label: {
                            Label("Add Sighting", systemImage: "plus")
                                .labelStyle(.iconOnly)
                                .font(.title3.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.glass)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ListLayoutButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SortMenu(selection: $sortOrder)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    FilterButton(isFiltering: isFiltering) { isShowingFilters = true }
                }
            }
        }
    }
}

private extension LifeListView {
    struct SightingLocation: Hashable {
        var country: String? = nil
        var place: String? = nil

        var title: String {
            let parts = [country, place].compactMap { $0 }
            return parts.isEmpty ? String(localized: "Unknown location") : parts.joined(separator: " – ")
        }

        static func forAnimal(_ animal: SeenAnimal) -> Self {
            var newest: (sighting: Sighting, location: Self)?
            for sighting in animal.allSightings {
                let name = sighting.location?.trimmingCharacters(in: .whitespacesAndNewlines)
                let place = name.flatMap { $0.isEmpty ? nil : $0 } ?? sighting.point?.formatted
                let location = Self(country: sighting.countryName, place: place)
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

    func sections(_ records: [SeenAnimal]) -> [RecordSection] {
        switch sortOrder {
        case .recent:
            var sections: [RecordSection] = []
            for record in records {
                let id = RecordSection.ID.month(record.firstSeen.formatted(.dateTime.month(.wide).year()))
                if sections.last?.id == id {
                    sections[sections.count - 1].records.append(record)
                } else {
                    sections.append(RecordSection(id: id, records: [record]))
                }
            }
            return sections
        case .location:
            let groups = Dictionary(grouping: records, by: SightingLocation.forAnimal)
            return groups.keys.sorted(by: SightingLocation.precedes).map {
                RecordSection(id: .location($0), records: groups[$0, default: []])
            }
        case .name, .taxonomy:
            return [RecordSection(id: .all, records: records)]
        }
    }

    func recordRows(_ records: [SeenAnimal], tagsByTaxon: [Int: [AnimalTag]],
                    sequence: AnimalSequence) -> some View {
        ForEach(records) { record in
            let page = AnimalPage(sequence: sequence, taxonID: record.taxonID)
            let recordTags = tagsByTaxon[record.taxonID] ?? []
            if layout == .cards {
                AnimalCard(taxonID: record.taxonID, group: record.group, title: record.displayName,
                           subtitle: record.commonName != nil ? record.scientificName : nil,
                           isSeen: true) {
                    LifeListRowDetails(record: record, tags: recordTags)
                }
                .animalCardRow(value: page)
            } else {
                NavigationLink(value: page) {
                    LifeListRow(record: record, tags: recordTags)
                }
            }
        }
        .onDelete { offsets in
            let selected = offsets.map { records[$0] }
            // Ask first when recorded sightings would be deleted too.
            if selected.contains(where: { !$0.allSightings.isEmpty }) {
                pendingDeletion = selected
            } else {
                delete(selected)
            }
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

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("\(records.count)")
                .font(.largeTitle.bold())
                .contentTransition(.numericText())
            (records.count == 1 ? Text("animal seen") : Text("animals seen"))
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
            if let photo = record.allPhotos.first {
                SightingPhotoThumbnail(photo: photo, size: 56, cornerRadius: 12)
            } else {
                TaxonPhotoView(taxonID: record.taxonID, group: record.group, style: .thumbnail)
                    .frame(width: 56, height: 56)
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
