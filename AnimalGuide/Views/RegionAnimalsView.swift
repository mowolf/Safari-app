import SwiftUI
import SwiftData

/// Every animal whose iNaturalist range overlaps the region.
struct RegionAnimalsView: View {
    enum SortOrder: String, CaseIterable, Identifiable {
        case name, scientificName, taxonomy
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: String(localized: "Common Name")
            case .scientificName: String(localized: "Scientific Name")
            case .taxonomy: String(localized: "Taxonomy")
            }
        }
    }

    let region: Region

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]

    @State private var animals: [Animal] = []
    @State private var groupCounts: [AnimalGroup: Int] = [:]
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var searchText = ""
    @State private var groupFilter: AnimalGroup?

    @AppStorage("hideSeen") private var hideSeen = false
    @AppStorage("onlyNamed") private var onlyNamed = false
    @AppStorage("sortOrder") private var sortOrder = SortOrder.name

    private var seenIDs: Set<Int> { Set(seenRecords.map(\.taxonID)) }

    private var visibleAnimals: [Animal] {
        let seen = seenIDs
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = animals.filter { animal in
            (groupFilter == nil || animal.group == groupFilter)
                && (!hideSeen || !seen.contains(animal.id))
                && (!onlyNamed || animal.hasCommonName)
                && (query.isEmpty || animal.searchKey.localizedStandardContains(query))
        }
        switch sortOrder {
        case .name:
            return filtered // the database already sorts by display name
        case .scientificName:
            return filtered.sorted { $0.scientificName < $1.scientificName }
        case .taxonomy:
            return filtered.sorted {
                ($0.className ?? "", $0.order ?? "", $0.family ?? "", $0.scientificName)
                    < ($1.className ?? "", $1.order ?? "", $1.family ?? "", $1.scientificName)
            }
        }
    }

    var body: some View {
        let seen = seenIDs
        let visible = visibleAnimals

        List {
            if !animals.isEmpty {
                Section {
                    RegionProgressView(
                        seen: animals.lazy.filter { seen.contains($0.id) }.count,
                        total: animals.count
                    )
                    GroupFilterBar(selection: $groupFilter, counts: groupCounts)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                ForEach(visible) { animal in
                    NavigationLink(value: animal) {
                        AnimalRow(animal: animal, isSeen: seen.contains(animal.id))
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        seenButton(for: animal, isSeen: seen.contains(animal.id))
                    }
                    .contextMenu {
                        seenButton(for: animal, isSeen: seen.contains(animal.id))
                        Link(destination: animal.iNaturalistURL) {
                            Label("Open in iNaturalist", systemImage: "safari")
                        }
                    }
                }
            } header: {
                if !animals.isEmpty {
                    Text("\(visible.count) animals")
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if let loadError {
                ContentUnavailableView("Could Not Load Animals", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else if visible.isEmpty {
                if searchText.isEmpty {
                    ContentUnavailableView("No Animals", systemImage: "pawprint",
                                           description: Text("No animals match the current filters."))
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search \(region.displayName)")
        .navigationTitle(region.displayName)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu("Filter", systemImage: "line.3.horizontal.decrease") {
                    Toggle("Hide Seen Animals", systemImage: "eye.slash", isOn: $hideSeen)
                    Toggle("Only With Common Names", systemImage: "character.bubble", isOn: $onlyNamed)
                    Picker("Sort By", systemImage: "arrow.up.arrow.down", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
        .task(id: region.id) { await load() }
    }

    private func seenButton(for animal: Animal, isSeen: Bool) -> some View {
        Button {
            withAnimation { modelContext.toggleSeen(animal) }
        } label: {
            if isSeen {
                Label("Unmark Seen", systemImage: "eye.slash")
            } else {
                Label("Mark Seen", systemImage: "checkmark.circle")
            }
        }
        .tint(isSeen ? .gray : .green)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let loaded = try await library.animals(in: region)
            animals = loaded
            groupCounts = loaded.reduce(into: [:]) { $0[$1.group, default: 0] += 1 }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

private struct RegionProgressView: View {
    let seen: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(seen)")
                    .font(.title.bold())
                    .contentTransition(.numericText())
                Text("of \(total) seen here")
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(seen), total: Double(max(total, 1)))
                .tint(.green)
        }
        .padding(.vertical, 4)
        .animation(.default, value: seen)
    }
}

/// Horizontally scrolling chips to restrict the list to one animal group.
struct GroupFilterBar: View {
    @Binding var selection: AnimalGroup?
    let counts: [AnimalGroup: Int]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(title: String(localized: "All"), symbol: "square.grid.2x2.fill",
                     count: counts.values.reduce(0, +), color: .accentColor, isSelected: selection == nil) {
                    selection = nil
                }
                ForEach(AnimalGroup.allCases.filter { counts[$0, default: 0] > 0 }) { group in
                    chip(title: group.title, symbol: group.symbol, count: counts[group, default: 0],
                         color: group.color, isSelected: selection == group) {
                        selection = selection == group ? nil : group
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(title: String, symbol: String, count: Int, color: Color,
                      isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label {
                Text("\(title) \(Text("\(count)").foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary))")
            } icon: {
                Image(systemName: symbol)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(isSelected ? AnyShapeStyle(color) : AnyShapeStyle(.fill.tertiary), in: .capsule)
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isSelected)
    }
}
