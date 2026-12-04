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
    }

    let node: BrowseNode

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(SeenStore.self) private var seenStore
    @Query private var tags: [AnimalTag]

    @State private var searchText = ""
    @State private var pendingUnmark: Animal?
    @State private var isShowingFilters = false
    /// Animals seen when the list appeared: Hide Seen hides only these, so an animal
    /// marked seen here stays in place until the list is left.
    @State private var hiddenSeen: Set<Int>?

    @AppStorage("hideSeen") private var hideSeen = false
    @AppStorage("onlyNamed") private var onlyNamed = false
    @AppStorage("listSortOrder") private var sortOrder = SortOrder.mostObserved
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.list

    /// Lists this long get an A–Z index when sorted by name.
    private static let indexThreshold = 40

    private var title: String { node == .root ? catalog.displayName : library.title(for: node) }

    /// The group chips only show in lists that mix groups.
    private var groupFilter: AnimalGroup? { node.group == nil ? catalog.listGroupFilter : nil }
    private var habitatFilter: HabitatFilter? { catalog.habitatFilter }

    /// The filters that are on, except the group (its chips are always visible).
    private var activeFilters: [ActiveFilter] {
        var filters: [ActiveFilter] = []
        if let habitatFilter {
            filters.append(.habitat(habitatFilter) { catalog.habitatFilter = nil })
        }
        filters += ActiveFilter.region(catalog)
        if hideSeen { filters.append(.hideSeen { hideSeen = false }) }
        if onlyNamed { filters.append(.onlyNamed { onlyNamed = false }) }
        return filters
    }

    private var isFiltering: Bool { groupFilter != nil || !activeFilters.isEmpty }

    private func clearFilters() {
        withAnimation {
            if node.group == nil { catalog.listGroupFilter = nil }
            catalog.habitatFilter = nil
            catalog.endemicOnly = false
            if catalog.locationFilter != nil { catalog.clearLocationFilter() }
            hideSeen = false
            onlyNamed = false
        }
    }

    /// The habitat filter needs the traits, which are loaded on first use.
    private var isLoadingHabitats: Bool { habitatFilter != nil && !catalog.traitsLoaded }

    /// Every filter except the group and habitat chips (which count against this).
    private func baseAnimals(_ animals: [Animal]) -> [Animal] {
        // Only reads the life list (and redraws with it) before `hiddenSeen` is taken.
        let hidden = hideSeen ? (hiddenSeen ?? seenStore.ids) : []
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return animals.filter { animal in
            !hidden.contains(animal.id)
                && (!onlyNamed || animal.hasCommonName)
                && (query.isEmpty || animal.searchKey.localizedStandardContains(query))
        }
    }

    private func sorted(_ animals: [Animal]) -> [Animal] {
        switch sortOrder {
        case .mostObserved:
            return animals // the catalog is ordered by observations in the region
        case .name:
            return animals.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .scientificName:
            return animals.sorted { $0.scientificName < $1.scientificName }
        case .taxonomy:
            // In the order of the sections the list shows.
            return TaxonomySection.sections(animals.sorted { $0.scientificName < $1.scientificName }) { $0 }
                .flatMap(\.items)
        }
    }

    /// Sections by first letter when sorted by name, else nil.
    private struct LetterSection {
        let letter: String
        var animals: [Animal]
    }

    private func letterSections(_ animals: [Animal]) -> [LetterSection]? {
        guard animals.count >= Self.indexThreshold, sortOrder == .name || sortOrder == .scientificName
        else { return nil }
        var sections: [LetterSection] = []
        for animal in animals {
            let name = sortOrder == .name ? animal.displayName : animal.scientificName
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
        let base = baseAnimals(animals)
        let inGroup = groupFilter.map { group in base.filter { $0.group == group } } ?? base
        let visible = isLoadingHabitats ? []
            : sorted(habitatFilter.map { habitat in inGroup.filter { habitat.matches(catalog.traits[$0.id]) } } ?? inGroup)
        let sequence = AnimalSequence(visible)
        let sections = letterSections(visible)
        let groupCounts: [AnimalGroup: Int] = base.reduce(into: [:]) { $0[$1.group, default: 0] += 1 }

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
                Section {} header: { Text("\(visible.count) animals") }
                ForEach(sections, id: \.letter) { section in
                    Section(section.letter) {
                        rows(section.animals, tagsByTaxon: tagsByTaxon, sequence: sequence)
                    }
                    .sectionIndexLabel(Text(section.letter))
                }
            } else if sortOrder == .taxonomy && !visible.isEmpty {
                // One section per family, like "Mammals – Rodents – Squirrels".
                Section {} header: { Text("\(visible.count) animals") }
                ForEach(TaxonomySection.sections(visible) { $0 }) { section in
                    Section(library.taxonomyTitle(section)) {
                        rows(section.items, tagsByTaxon: tagsByTaxon, sequence: sequence)
                    }
                }
            } else {
                Section {
                    rows(visible, tagsByTaxon: tagsByTaxon, sequence: sequence)
                } header: {
                    if !animals.isEmpty {
                        Text("\(visible.count) animals")
                    }
                }
            }
        }
        .listSectionIndexVisibility(sections == nil ? .hidden : .visible)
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
                        Button("Show All Habitats") { catalog.habitatFilter = nil }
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
                    ContentUnavailableView {
                        Label("No Animals", systemImage: "pawprint")
                    } description: {
                        Text("No animals match the current filters.")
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
        .task {
            // For the habitat chips and their counts.
            await catalog.loadTraits()
        }
        .unmarkSeenConfirmation($pendingUnmark)
        .searchable(text: $searchText, prompt: "Search \(title)")
        .navigationTitle(title)
        .toolbar {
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
        .sheet(isPresented: $isShowingFilters) {
            AnimalFilterSheet(groups: node.group == nil
                                ? (counts: groupCounts, selection: Bindable(catalog).listGroupFilter) : nil,
                              habitatCounts: habitatCounts(inGroup),
                              showsRegionFilters: true,
                              hideSeen: $hideSeen,
                              onlyNamed: $onlyNamed,
                              resultCount: visible.count,
                              isFiltering: isFiltering,
                              clearAll: clearFilters)
        }
    }

    private func habitatCounts(_ animals: [Animal]) -> [HabitatFilter: Int] {
        var counts: [HabitatFilter: Int] = [:]
        for animal in animals {
            guard let traits = catalog.traits[animal.id] else { continue }
            for habitat in HabitatFilter.allCases where habitat.matches(traits) {
                counts[habitat, default: 0] += 1
            }
        }
        return counts
    }

    private func rows(_ animals: [Animal], tagsByTaxon: [Int: [AnimalTag]],
                      sequence: AnimalSequence) -> some View {
        ForEach(animals) { animal in
            let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
            let page = AnimalPage(sequence: sequence, taxonID: animal.id)
            let animalTags = tagsByTaxon[animal.id] ?? []
            SeenReader(taxonID: animal.id) { isSeen in
                if layout == .cards {
                    AnimalCard(animal: animal,
                               isSeen: isSeen,
                               showsGroup: node.group == nil,
                               isEndemic: catalog.isEndemic(animal),
                               tags: animalTags)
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
