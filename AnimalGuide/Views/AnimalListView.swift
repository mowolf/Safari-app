import SwiftUI
import SwiftData

/// Species list for a browse node (a whole region, a group, an order, a family …).
struct AnimalListView: View {
    enum SortOrder: String, SortOption {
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
        var catalogOrder: AnimalOrder {
            switch self {
            case .mostObserved: .observations
            case .name: .name
            case .scientificName: .scientificName
            case .taxonomy: .taxonomy
            }
        }
    }

    let node: BrowseNode

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.kingdom) private var kingdom
    @Environment(\.modelContext) private var modelContext
    @Environment(SeenStore.self) private var seenStore
    @Query private var tags: [AnimalTag]

    @State private var searchText = ""
    @State private var pendingUnmark: Animal?
    @State private var isShowingFilters = false
    /// Animals seen when the list appeared: Hide Seen hides only these, so an animal
    /// marked seen here stays in place until the list is left.
    @State private var hiddenSeen: Set<Int>?
    /// How many rows are built. The world has ~170,000 animals: a List of all of them
    /// (each row with its own actions and observers) ran out of memory and crashed.
    @State private var visibleLimit = AnimalListView.pageSize

    @AppStorage("hideSeen") private var hideSeen = false
    @AppStorage("onlyNamed") private var onlyNamed = false
    @AppStorage("listSortOrder") private var sortOrder = SortOrder.mostObserved
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.standard

    /// Lists this long get an A–Z index when sorted by name.
    private static let indexThreshold = 40
    /// Rows added per "Show More".
    private static let pageSize = 500

    private var title: String { node == .root ? catalog.displayName : library.title(for: node) }
    private var displayedSortOrder: SortOrder {
        sortOrder == .taxonomy && !node.supportsTaxonomySort ? .scientificName : sortOrder
    }
    private var sortSelection: Binding<SortOrder> {
        Binding(get: { displayedSortOrder }, set: { sortOrder = $0 })
    }

    /// The group chips only show in lists that mix groups.
    private var groupFilter: AnimalGroup? { node.group == nil ? catalog.listGroupFilter : nil }

    /// The filters that are on, except the group (its chips are always visible).
    private var activeFilters: [ActiveFilter] {
        var filters = ActiveFilter.region(catalog)
        if hideSeen { filters.append(.hideSeen { hideSeen = false }) }
        if onlyNamed { filters.append(.onlyNamed { onlyNamed = false }) }
        return filters
    }

    private var isFiltering: Bool { groupFilter != nil || !activeFilters.isEmpty }

    private func clearFilters() {
        withAnimation {
            if node.group == nil { catalog.listGroupFilter = nil }
            catalog.traitFilters = BrowseTraitFilters()
            catalog.endemicOnly = false
            catalog.hideIntroduced = false
            if catalog.locationFilter != nil { catalog.clearLocationFilter() }
            hideSeen = false
            onlyNamed = false
        }
    }

    /// Every filter except the group chips (which count against this), keeping the order.
    private func baseAnimals(_ animals: [Animal]) -> [Animal] {
        // Only reads the life list (and redraws with it) before `hiddenSeen` is taken.
        let hidden = hideSeen ? (hiddenSeen ?? seenStore.ids) : []
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !hidden.isEmpty || onlyNamed || !query.isEmpty else { return animals }
        let matches = query.isEmpty ? nil : catalog.searchMatcher(query)
        return animals.filter { animal in
            !hidden.contains(animal.id)
                && (!onlyNamed || animal.hasCommonName)
                && (matches?(animal) ?? true)
        }
    }

    /// Sections by first letter when sorted by name, else nil.
    private struct LetterSection {
        let letter: String
        var animals: [Animal]
    }

    private func letterSections(_ animals: [Animal]) -> [LetterSection]? {
        guard animals.count >= Self.indexThreshold, displayedSortOrder == .name || displayedSortOrder == .scientificName
        else { return nil }
        var sections: [LetterSection] = []
        for animal in animals {
            let name = displayedSortOrder == .name ? animal.displayName : animal.scientificName
            let letter = Self.indexLetter(name)
            if sections.last?.letter == letter {
                sections[sections.count - 1].animals.append(animal)
            } else {
                sections.append(LetterSection(letter: letter, animals: [animal]))
            }
        }
        return sections
    }

    private static func indexLetter(_ name: String) -> String {
        guard let first = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).first,
              first.isLetter else { return "#" }
        return String(first).uppercased()
    }

    var body: some View {
        let tagsByTaxon = tags.byTaxon()
        let animals = catalog.animals(in: node)
        // Sorted once by the catalog (cached); the filters below keep that order.
        let base = baseAnimals(catalog.animals(in: node, sortedBy: displayedSortOrder.catalogOrder))
        let inGroup = groupFilter.map { group in base.filter { $0.group == group } } ?? base
        let visible = catalog.isLoadingTraitFilters ? [] : inGroup
        let shown = Array(visible.prefix(visibleLimit))
        let taxonomy = displayedSortOrder == .taxonomy
            ? TaxonomySection.sections(shown, taxonomy: AnimalTaxonomy.init) : nil
        let sequence = AnimalSequence(taxonomy?.flatMap(\.items) ?? shown)
        let sections = letterSections(shown)
        let groupCounts: [AnimalGroup: Int] = node.group != nil ? [:]
            : base.reduce(into: [:]) { $0[$1.group, default: 0] += 1 }

        List {
            if !animals.isEmpty {
                Section {
                    SeenProgressView(animals: animals, label: String(localized: "seen"))
                    // The location filter itself shows as a chip; this is for looking it up.
                    if catalog.isUpdatingLocation || catalog.locationError != nil {
                        LocationFilterBanner()
                    }
                }
            }
            if !animals.isEmpty && (node.group == nil || !activeFilters.isEmpty) {
                // Own section: sharing one with the progress card cut off the
                // card's rounded bottom and left a separator above the chips.
                Section {
                    VStack(spacing: 0) {
                        if node.group == nil {
                            GroupFilterBar(selection: Bindable(catalog).listGroupFilter, counts: groupCounts)
                        }
                        ActiveFiltersRow(filters: activeFilters, alwaysShowsClearAll: groupFilter != nil,
                                         clearAll: clearFilters)
                            .padding(.bottom, 2)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            if let sections {
                Section {} header: { Text(kingdom.key("\(visible.count) animals", "\(visible.count) plants")) }
                ForEach(sections, id: \.letter) { section in
                    Section(section.letter) {
                        rows(section.animals, tagsByTaxon: tagsByTaxon, sequence: sequence)
                    }
                    .sectionIndexLabel(Text(section.letter))
                }
            } else if let taxonomy, !shown.isEmpty {
                Section {} header: { Text(kingdom.key("\(visible.count) animals", "\(visible.count) plants")) }
                TaxonomyListSections(sections: taxonomy, node: node) {
                    rows($0, tagsByTaxon: tagsByTaxon, sequence: sequence)
                }
            } else {
                Section {
                    rows(shown, tagsByTaxon: tagsByTaxon, sequence: sequence)
                } header: {
                    if !animals.isEmpty {
                        Text(kingdom.key("\(visible.count) animals", "\(visible.count) plants"))
                    }
                }
            }
            if shown.count < visible.count {
                Section {
                    Button {
                        visibleLimit += Self.pageSize
                    } label: {
                        Label(kingdom.key("Show More Animals", "Show More Plants"), systemImage: "plus.circle")
                    }
                    // Scrolling to the end loads the next page by itself.
                    .onAppear { visibleLimit += Self.pageSize }
                } footer: {
                    Text(kingdom.key("Showing \(shown.count) of \(visible.count) animals.", "Showing \(shown.count) of \(visible.count) plants."))
                }
            }
        }
        .listSectionIndexVisibility(sections == nil ? .hidden : .visible)
        .overlay {
            if catalog.isLoading || catalog.isLoadingTraitFilters {
                ProgressView()
            } else if visible.isEmpty {
                if catalog.locationFilter != nil && searchText.isEmpty && catalog.traitFilters.isEmpty {
                    ContentUnavailableView {
                        Label(kingdom.key("No Animals Here", "No Plants Here"), systemImage: "mappin.slash")
                    } description: {
                        Text(kingdom.key("None of these animals live at this place.", "None of these plants live at this place."))
                    } actions: {
                        Button(kingdom.key("Show All Animals", "Show All Plants")) { catalog.clearLocationFilter() }
                    }
                } else if catalog.endemicOnly && searchText.isEmpty && catalog.traitFilters.isEmpty {
                    ContentUnavailableView {
                        Label(kingdom.key("No Endemic Animals", "No Endemic Plants"), systemImage: "star.slash")
                    } description: {
                        Text(kingdom.key("None of these animals live only in \(catalog.displayName).", "None of these plants live only in \(catalog.displayName)."))
                    } actions: {
                        Button(kingdom.key("Show All Animals", "Show All Plants")) { catalog.endemicOnly = false }
                    }
                } else if searchText.isEmpty {
                    ContentUnavailableView {
                        Label(kingdom.key("No Animals", "No Plants"), systemImage: kingdom == .plants ? "leaf" : "pawprint")
                    } description: {
                        Text(kingdom.key("No animals match the current filters.", "No plants match the current filters."))
                    } actions: {
                        Button("Clear All Filters", action: clearFilters)
                    }
                } else {
                    ContentUnavailableView.search(text: searchText)
                }
            }
        }
        .onAppear { hiddenSeen = seenStore.ids }
        .onChange(of: hideSeen) { hiddenSeen = seenStore.ids }
        // A new filter, search or order starts again from the top of the list.
        .onChange(of: searchText) { visibleLimit = Self.pageSize }
        .onChange(of: sortOrder) { visibleLimit = Self.pageSize }
        .onChange(of: hideSeen) { visibleLimit = Self.pageSize }
        .onChange(of: onlyNamed) { visibleLimit = Self.pageSize }
        .onChange(of: catalog.listGroupFilter) { visibleLimit = Self.pageSize }
        .task {
            if !catalog.traitFilters.isEmpty { await catalog.loadTraits() }
        }
        .unmarkSeenConfirmation($pendingUnmark)
        .searchable(text: $searchText, prompt: "Search \(title)")
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ListLayoutButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                SortMenu(selection: sortSelection,
                         options: SortOrder.allCases.filter { $0 != .taxonomy || node.supportsTaxonomySort })
            }
            ToolbarItem(placement: .topBarTrailing) {
                FilterButton(isFiltering: isFiltering) { isShowingFilters = true }
            }
        }
        .sheet(isPresented: $isShowingFilters) {
            AnimalFilterSheet(groups: node.group == nil
                                ? (counts: groupCounts, selection: Bindable(catalog).listGroupFilter) : nil,
                              showsTraitFilters: true,
                              showsRegionFilters: true,
                              hideSeen: $hideSeen,
                              onlyNamed: $onlyNamed,
                              resultCount: visible.count,
                              isFiltering: isFiltering,
                              clearAll: clearFilters)
        }
    }



    private func card(_ animal: Animal, isSeen: Bool, tags: [AnimalTag]) -> some View {
        AnimalCard(animal: animal,
                   isSeen: isSeen,
                   showsGroup: node.group == nil,
                   isEndemic: catalog.isEndemic(animal),
                   tags: tags)
    }

    private func rows(_ animals: [Animal], tagsByTaxon: [Int: [AnimalTag]],
                      sequence: AnimalSequence) -> some View {
        AdaptiveRows(items: animals, usesGrid: layout == .cards) { animal in
            SeenReader(taxonID: animal.id) { isSeen in
                card(animal, isSeen: isSeen, tags: tagsByTaxon[animal.id] ?? [])
                    .opensInStack(AnimalPage(sequence: sequence, taxonID: animal.id))
                    .seenMenu(for: animal, isSeen: isSeen) {
                        modelContext.toggleSeen(animal) { pendingUnmark = $0 }
                    }
            }
        } row: { animal in
            let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
            let page = AnimalPage(sequence: sequence, taxonID: animal.id)
            let animalTags = tagsByTaxon[animal.id] ?? []
            SeenReader(taxonID: animal.id) { isSeen in
                if layout == .cards {
                    card(animal, isSeen: isSeen, tags: animalTags)
                        .animalCardRow(value: page)
                        .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                } else {
                    NavigationLink(value: page) {
                        AnimalRow(animal: animal,
                                  isSeen: isSeen,
                                  showsGroup: node.group == nil,
                                  isEndemic: catalog.isEndemic(animal),
                                  tags: animalTags,
                                  onToggleSeen: toggle)
                    }
                    .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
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
                .tint(Color.seen)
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
        FilterChip(title: title, symbol: symbol, count: count, color: color, isSelected: isSelected, action: action)
    }
}

/// A selectable capsule with a symbol, a title and a count.
struct FilterChip: View {
    let title: String
    let symbol: String
    let count: Int
    let color: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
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
