import SwiftUI
import SwiftData

/// The user's single lifetime list of every animal marked as seen.
struct LifeListView: View {
    enum SortOrder: String, CaseIterable, Identifiable {
        case recent, name
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: String(localized: "Recently Added")
            case .name: String(localized: "Name")
            }
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SeenAnimal.seenAt, order: .reverse) private var records: [SeenAnimal]
    @State private var searchText = ""
    @State private var groupFilter: AnimalGroup?
    @AppStorage("lifeListSort") private var sortOrder = SortOrder.recent
    @State private var pendingDeletion: [SeenAnimal] = []
    @Query(sort: \AnimalTag.createdAt) private var tags: [AnimalTag]

    /// The wishlist first, then the other tags in the order they were made.
    private var sortedTags: [AnimalTag] {
        Array(tags.filter(\.isWishlist).prefix(1)) + tags.filter { !$0.isWishlist }
    }

    private var visibleRecords: [SeenAnimal] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = records.filter {
            (groupFilter == nil || $0.group == groupFilter)
                && (query.isEmpty
                    || $0.displayName.localizedStandardContains(query)
                    || $0.scientificName.localizedStandardContains(query))
        }
        switch sortOrder {
        case .recent:
            return filtered
        case .name:
            return filtered.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        }
    }

    var body: some View {
        NavigationStack {
            let visible = visibleRecords
            let tagsByTaxon = tags.byTaxon()
            let sequence = AnimalSequence(taxonIDs: visible.map(\.taxonID))
            List {
                if !records.isEmpty {
                    Section {
                        LifeListSummary(records: records)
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
                        GroupFilterBar(selection: $groupFilter,
                                       counts: records.reduce(into: [:]) { $0[$1.group, default: 0] += 1 })
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                Section {
                    ForEach(visible) { record in
                        NavigationLink(value: AnimalPage(sequence: sequence, taxonID: record.taxonID)) {
                            LifeListRow(record: record, tags: tagsByTaxon[record.taxonID] ?? [])
                        }
                    }
                    .onDelete { offsets in
                        let selected = offsets.map { visible[$0] }
                        // Ask first when recorded sightings would be deleted too, as elsewhere.
                        if selected.contains(where: { !$0.allSightings.isEmpty }) {
                            pendingDeletion = selected
                        } else {
                            delete(selected)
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
            .searchable(text: $searchText, prompt: "Search your life list")
            .navigationTitle("Life List")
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
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Sort", systemImage: "arrow.up.arrow.down") {
                        Picker("Sort By", selection: $sortOrder) {
                            ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
            }
        }
    }
}

private extension LifeListView {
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
                if let summary = record.sightingSummary {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                TagBadges(tags: tags)
            }
        }
        .padding(.vertical, 2)
    }
}
