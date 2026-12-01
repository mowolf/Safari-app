import SwiftUI
import SwiftData

/// Species list for a browse node (a whole region, a group, an order, a family …).
struct AnimalListView: View {
    enum SortOrder: String, CaseIterable, Identifiable {
        case mostObserved, name, scientificName, taxonomy
        var id: String { rawValue }
        var title: String {
            switch self {
            case .mostObserved: String(localized: "Most Observed")
            case .name: String(localized: "Common Name")
            case .scientificName: String(localized: "Scientific Name")
            case .taxonomy: String(localized: "Taxonomy")
            }
        }
    }

    let node: BrowseNode

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]
    @Query private var tags: [AnimalTag]

    @State private var searchText = ""
    @State private var pendingUnmark: Animal?
    @State private var groupFilter: AnimalGroup?
    @State private var habitatFilter: HabitatFilter?
    @State private var isPickingLocation = false

    @AppStorage("hideSeen") private var hideSeen = false
    @AppStorage("onlyNamed") private var onlyNamed = false
    @AppStorage("listSortOrder") private var sortOrder = SortOrder.mostObserved

    private var title: String { node == .root ? catalog.displayName : library.title(for: node) }
    private var hasActiveFilter: Bool { catalog.endemicOnly || catalog.locationFilter != nil || hideSeen || onlyNamed
        || habitatFilter != nil }

    /// The habitat filter needs the traits, which are loaded on first use.
    private var isLoadingHabitats: Bool { habitatFilter != nil && !catalog.traitsLoaded }

    private func visibleAnimals(_ animals: [Animal], seen: Set<Int>) -> [Animal] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered = animals.filter { animal in
            (groupFilter == nil || animal.group == groupFilter)
                && (!hideSeen || !seen.contains(animal.id))
                && (!onlyNamed || animal.hasCommonName)
                && (habitatFilter?.matches(catalog.traits[animal.id]) ?? true)
                && (query.isEmpty || animal.searchKey.localizedStandardContains(query))
        }
        switch sortOrder {
        case .mostObserved:
            return filtered // the catalog is ordered by observations in the region
        case .name:
            return filtered.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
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
        let seen = Set(seenRecords.map(\.taxonID))
        let tagsByTaxon = tags.byTaxon()
        let animals = catalog.animals(in: node)
        let visible = isLoadingHabitats ? [] : visibleAnimals(animals, seen: seen)
        let sequence = AnimalSequence(visible)

        List {
            if !animals.isEmpty {
                Section {
                    RegionProgressView(seen: animals.lazy.filter { seen.contains($0.id) }.count,
                                       total: animals.count,
                                       label: String(localized: "seen"))
                    if catalog.showsLocationStatus {
                        LocationFilterBanner()
                    }
                    if let habitatFilter {
                        HStack {
                            CompactLabel(String(localized: "Habitat: \(habitatFilter.title)"),
                                         systemImage: habitatFilter.symbol)
                                .font(.subheadline)
                                .foregroundStyle(.tint)
                                .lineLimit(2)
                            Spacer()
                            Button("Show All") { self.habitatFilter = nil }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                        }
                    }
                }
                // Own section: sharing one with the progress card cut off the
                // card's rounded bottom and left a separator above the chips.
                if node.group == nil {
                    Section {
                        GroupFilterBar(selection: $groupFilter,
                                       counts: animals.reduce(into: [:]) { $0[$1.group, default: 0] += 1 })
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
            }

            Section {
                ForEach(visible) { animal in
                    let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
                    NavigationLink(value: AnimalPage(sequence: sequence, taxonID: animal.id)) {
                        AnimalRow(animal: animal,
                                  isSeen: seen.contains(animal.id),
                                  showsGroup: node.group == nil,
                                  isEndemic: catalog.isEndemic(animal),
                                  tags: tagsByTaxon[animal.id] ?? [],
                                  onToggleSeen: toggle)
                    }
                    .seenActions(for: animal, isSeen: seen.contains(animal.id), toggle: toggle)
                }
            } header: {
                if !animals.isEmpty {
                    Text("\(visible.count) animals")
                }
            }
        }
        .overlay {
            if catalog.isLoading || isLoadingHabitats {
                ProgressView()
            } else if visible.isEmpty {
                if let habitatFilter, searchText.isEmpty {
                    ContentUnavailableView {
                        Label("No Animals in This Habitat", systemImage: habitatFilter.symbol)
                    } description: {
                        Text("None of these animals are known to live in this habitat.")
                    } actions: {
                        Button("Show All Habitats") { self.habitatFilter = nil }
                    }
                } else if catalog.locationFilter != nil && searchText.isEmpty {
                    ContentUnavailableView {
                        Label("No Animals Here", systemImage: "mappin.slash")
                    } description: {
                        Text("None of these animals live at this place.")
                    } actions: {
                        Button("Show All Animals") { catalog.clearLocationFilter() }
                    }
                } else if catalog.endemicOnly && searchText.isEmpty {
                    ContentUnavailableView {
                        Label("No Endemic Animals", systemImage: "star.slash")
                    } description: {
                        Text("None of these animals live only in \(catalog.displayName).")
                    } actions: {
                        Button("Show All Animals") { catalog.endemicOnly = false }
                    }
                } else if searchText.isEmpty {
                    ContentUnavailableView("No Animals", systemImage: "pawprint",
                                           description: Text("No animals match the current filters."))
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .task(id: habitatFilter) {
            if habitatFilter != nil { await catalog.loadTraits() }
        }
        .unmarkSeenConfirmation($pendingUnmark)
        .locationFilterMapSheet(isPresented: $isPickingLocation)
        .searchable(text: $searchText, prompt: "Search \(title)")
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Filter", systemImage: hasActiveFilter
                     ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") {
                    RegionFilterMenuItems(isPickingLocation: $isPickingLocation)
                    Picker(selection: $habitatFilter) {
                        Label("Any Habitat", systemImage: "globe.europe.africa").tag(HabitatFilter?.none)
                        ForEach(HabitatFilter.allCases) { habitat in
                            Label(habitat.title, systemImage: habitat.symbol).tag(Optional(habitat))
                        }
                    } label: {
                        Label("Habitat", systemImage: "mountain.2")
                        if let habitatFilter { Text(habitatFilter.title) }
                    }
                    .pickerStyle(.menu)
                    Toggle("Hide Seen Animals", systemImage: "eye.slash", isOn: $hideSeen)
                    Toggle("Only With Common Names", systemImage: "character.bubble", isOn: $onlyNamed)
                    Picker("Sort By", systemImage: "arrow.up.arrow.down", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
            }
        }
    }
}

struct RegionProgressView: View {
    let seen: Int
    let total: Int
    var label = String(localized: "seen here")

    @Environment(\.showLifeList) private var showLifeList

    var body: some View {
        Button {
            showLifeList?()
        } label: {
            HStack {
                progress
                if showLifeList != nil {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(showLifeList == nil)
        .accessibilityHint(Text("Opens your life list"))
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(seen)")
                    .font(.title.bold())
                    .contentTransition(.numericText())
                Text("of \(total) \(label)")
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
            CompactLabel(Text("\(title) \(Text("\(count)").foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary))"),
                         systemImage: symbol, spacing: 6)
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
