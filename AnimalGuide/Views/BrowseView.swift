import SwiftUI
import SwiftData

/// One level of the hierarchy. The root lists the animal groups (Mammals,
/// Birds, …); below that come classes, orders and families. The search bar
/// searches every animal and group inside the node.
struct BrowseView: View {
    let node: BrowseNode
    var changeRegion: (() -> Void)?

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(SeenStore.self) private var seenStore
    @Query private var tags: [AnimalTag]
    @State private var searchText = ""
    @State private var pendingUnmark: Animal?
    @State private var isShowingFilters = false
    /// Set by the filter sheet's region row; the picker opens once the sheet is gone.
    @State private var changesRegionAfterFilters = false
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.list
    @AppStorage("browseSearchSort") private var sortOrder = AnimalListView.SortOrder.mostObserved

    private static let searchLimit = 150

    private var isRoot: Bool { node == .root }
    private var title: String { isRoot ? catalog.displayName : library.title(for: node) }
    private var displayedSort: AnimalListView.SortOrder {
        sortOrder == .taxonomy && !node.supportsTaxonomySort ? .scientificName : sortOrder
    }

    var body: some View {
        let animals = catalog.animals(in: node)
        let query = searchText.trimmingCharacters(in: .whitespaces)

        List {
            if query.isEmpty {
                // Read only here: search results read the life list per row (`SeenReader`).
                let seen = seenStore.ids
                let filters = ActiveFilter.region(catalog)
                Section {
                    if !animals.isEmpty {
                        RegionProgressView(seen: animals.lazy.filter { seen.contains($0.id) }.count,
                                           total: animals.count,
                                           label: isRoot ? String(localized: "seen here") : String(localized: "seen"))
                        NavigationLink(value: SpeciesList(node: node)) {
                            Label("All \(animals.count) species", systemImage: "list.bullet")
                        }
                    }
                    // The location filter itself shows as a chip; this is for looking it up.
                    if catalog.isUpdatingLocation || catalog.locationError != nil {
                        LocationFilterBanner()
                    }
                }
                // The chips sit close to the card above and the section below.
                .listSectionSpacing(filters.isEmpty ? .default : .custom(4))
                if !filters.isEmpty {
                    Section {
                        ActiveFiltersRow(filters: filters, clearAll: clearFilters)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    .listSectionSpacing(.custom(4))
                }
                if isRoot {
                    groupsSection(animals: animals, seen: seen)
                } else if let level = node.nextLevel(for: animals) {
                    levelSection(level, seen: seen)
                }
            } else {
                searchResults(query: query, animals: animals, tagsByTaxon: tags.byTaxon())
            }
        }
        .overlay {
            if catalog.isLoading || catalog.isLoadingTraitFilters {
                ProgressView()
            } else if animals.isEmpty && !catalog.traitFilters.isEmpty && query.isEmpty {
                ContentUnavailableView {
                    Label("No Animals", systemImage: "pawprint")
                } description: {
                    Text("No animals match the current filters.")
                } actions: {
                    Button("Clear All Filters", action: clearFilters)
                }
            } else if animals.isEmpty && catalog.locationFilter != nil && query.isEmpty {
                ContentUnavailableView {
                    Label("No Animals Here", systemImage: "mappin.slash")
                } description: {
                    Text("None of these animals live at this place.")
                } actions: {
                    Button("Show All Animals") { catalog.clearLocationFilter() }
                }
            } else if animals.isEmpty && catalog.endemicOnly && query.isEmpty {
                ContentUnavailableView {
                    Label("No Endemic Animals", systemImage: "star.slash")
                } description: {
                    Text("None of these animals live only in \(catalog.displayName).")
                } actions: {
                    Button("Show All Animals") { catalog.endemicOnly = false }
                }
            } else if let error = catalog.loadError {
                ContentUnavailableView("Could Not Load Animals", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            }
        }
        .task(id: catalog.traitFilters.isEmpty) {
            if !catalog.traitFilters.isEmpty { await catalog.loadTraits() }
        }
        .unmarkSeenConfirmation($pendingUnmark)
        .searchable(text: $searchText,
                    prompt: isRoot ? Text("Search all animals in \(title)") : Text("Search \(title)"))
        .navigationTitle(title)
        .regionTitleMenu(changeRegion)
        .toolbar {
            if changeRegion != nil {
                ToolbarItem(placement: .topBarLeading) {
                    SettingsButton()
                }
                ToolbarSpacer(.fixed, placement: .topBarLeading)
                ToolbarItem(placement: .topBarLeading) {
                    OfflineButton()
                }
            }
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    ListLayoutButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SortMenu(selection: Binding(get: { displayedSort }, set: { sortOrder = $0 }),
                             options: AnimalListView.SortOrder.allCases.filter {
                                 $0 != .taxonomy || node.supportsTaxonomySort
                             })
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                FilterButton(isFiltering: isFiltering) { isShowingFilters = true }
            }
        }
        #if SCREENSHOTS
        .task {
            guard ScreenshotMode.showsFilters, changeRegion != nil else { return }
            catalog.traitFilters = ScreenshotMode.exploreFilters
            try? await Task.sleep(for: .seconds(3))
            isShowingFilters = true
        }
        // Pushed like a tapped animal, not opened as a link's sheet.
        .navigationDestination(isPresented: .constant(changeRegion != nil && ScreenshotMode.animal != nil)) {
            if let id = ScreenshotMode.animal { AnimalLoaderView(taxonID: id) }
        }
        #endif
        .sheet(isPresented: $isShowingFilters, onDismiss: {
            if changesRegionAfterFilters {
                changesRegionAfterFilters = false
                changeRegion?()
            }
        }) {
            AnimalFilterSheet(showsTraitFilters: true, showsRegionFilters: true,
                              changeRegion: changeRegion == nil ? nil : { changesRegionAfterFilters = true } as () -> Void,
                              resultCount: animals.count,
                              isFiltering: isFiltering,
                              clearAll: clearFilters)
        }
    }

    // MARK: Filters

    private var isFiltering: Bool { catalog.endemicOnly || catalog.locationFilter != nil || !catalog.traitFilters.isEmpty }

    private func clearFilters() {
        withAnimation {
            catalog.endemicOnly = false
            catalog.traitFilters = BrowseTraitFilters()
            if catalog.locationFilter != nil { catalog.clearLocationFilter() }
        }
    }

    // MARK: Levels

    private func groupsSection(animals: [Animal], seen: Set<Int>) -> some View {
        let byGroup = Dictionary(grouping: animals, by: \.group)
        return Section("Animal Groups") {
            ForEach(AnimalGroup.allCases.filter { byGroup[$0] != nil }) { group in
                let members = byGroup[group] ?? []
                NavigationLink(value: BrowseNode(group: group)) {
                    TaxonNodeRow(title: group.title,
                                 subtitle: nil,
                                 // `animals` is ordered most observed first.
                                 icon: .group(group, photoID: members.first?.id),
                                 count: members.count,
                                 seenCount: members.lazy.filter { seen.contains($0.id) }.count)
                }
            }
        }
    }

    private func levelSection(_ level: BrowseNode.Level, seen: Set<Int>) -> some View {
        Section(level.rank.pluralTitle) {
            ForEach(level.children) { child in
                let taxon = library.higherTaxon(level.rank, child.value)
                NavigationLink(value: node.child(rank: level.rank, value: child.value)) {
                    TaxonNodeRow(title: taxon?.displayName ?? child.value ?? String(localized: "Unclassified"),
                                 subtitle: taxon?.commonName != nil ? taxon?.scientificName : nil,
                                 icon: .taxon(child.animals.first?.id ?? taxon?.id,
                                              node.group ?? child.animals.first?.group ?? .other),
                                 count: child.animals.count,
                                 seenCount: child.animals.lazy.filter { seen.contains($0.id) }.count)
                }
            }
        }
    }

    // MARK: Search

    private struct GroupMatch: Identifiable {
        let rank: TaxonRank
        let value: String
        let taxon: HigherTaxon?
        let group: AnimalGroup
        let count: Int
        /// Most observed animal of the group in the selected regions, shown as its photo.
        let representativeID: Int
        var id: String { HigherTaxon.key(rank, value) }
    }

    @ViewBuilder
    private func searchResults(query: String, animals: [Animal],
                               tagsByTaxon: [Int: [AnimalTag]]) -> some View {
        let groups = matchingGroups(query: query, animals: animals)
        let matches = animals.filter { catalog.matchesSearch($0, query: query) }
        let shown = Array(sortedMatches(matches).prefix(Self.searchLimit))
        let taxonomy = displayedSort == .taxonomy
            ? TaxonomySection.sections(shown, taxonomy: AnimalTaxonomy.init) : nil
        let sequence = AnimalSequence(taxonomy?.flatMap(\.items) ?? shown)

        if !groups.isEmpty {
            Section("Groups") {
                ForEach(groups.prefix(20)) { match in
                    NavigationLink(value: searchNode(for: match)) {
                        TaxonNodeRow(title: match.taxon?.displayName ?? match.value,
                                     subtitle: match.taxon?.commonName != nil ? match.value : nil,
                                     icon: .taxon(match.representativeID, match.group),
                                     count: match.count,
                                     seenCount: nil)
                    }
                }
            }
        }
        if let taxonomy, !shown.isEmpty {
            TaxonomyListSections(sections: taxonomy, node: node) {
                searchRows($0, tagsByTaxon: tagsByTaxon, sequence: sequence)
            }
            if matches.count > Self.searchLimit {
                Section {} footer: {
                    Text("Showing \(Self.searchLimit) of \(matches.count) matches. Refine your search to see more.")
                }
            }
        } else {
            Section {
                searchRows(shown, tagsByTaxon: tagsByTaxon, sequence: sequence)
            } header: {
                if !matches.isEmpty { Text("Animals") }
            } footer: {
                if matches.count > Self.searchLimit {
                    Text("Showing \(Self.searchLimit) of \(matches.count) matches. Refine your search to see more.")
                }
            }
        }
        if groups.isEmpty && matches.isEmpty {
            ContentUnavailableView.search(text: query)
                .listRowBackground(Color.clear)
        }
    }

    private func sortedMatches(_ animals: [Animal]) -> [Animal] {
        switch displayedSort {
        case .mostObserved: animals
        case .name: catalog.sortedByName(animals)
        case .scientificName, .taxonomy: animals.sorted { $0.scientificName < $1.scientificName }
        }
    }

    private func searchRows(_ animals: [Animal], tagsByTaxon: [Int: [AnimalTag]],
                            sequence: AnimalSequence) -> some View {
        ForEach(animals) { animal in
            let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
            let page = AnimalPage(sequence: sequence, taxonID: animal.id)
            SeenReader(taxonID: animal.id) { isSeen in
                if layout == .cards {
                    AnimalCard(animal: animal,
                               isSeen: isSeen,
                               showsGroup: node.group == nil,
                               isEndemic: catalog.isEndemic(animal),
                               tags: tagsByTaxon[animal.id] ?? [])
                        .animalCardRow(value: page)
                        .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                } else {
                    NavigationLink(value: page) {
                        AnimalRow(animal: animal,
                                  isSeen: isSeen,
                                  showsGroup: node.group == nil,
                                  isEndemic: catalog.isEndemic(animal),
                                  tags: tagsByTaxon[animal.id] ?? [],
                                  onToggleSeen: toggle)
                    }
                    .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                }
            }
        }
    }

    /// Classes, orders and families inside the node whose common or scientific name matches.
    private func matchingGroups(query: String, animals: [Animal]) -> [GroupMatch] {
        let constrained = Set(node.constraints.map(\.rank))
        // `animals` is sorted most observed first, so the first animal seen for a
        // group is its most observed member in the selected regions.
        var counts: [String: (rank: TaxonRank, value: String, group: AnimalGroup, count: Int, representativeID: Int)] = [:]
        for animal in animals {
            for rank in TaxonRank.allCases where !constrained.contains(rank) {
                guard let value = rank.value(of: animal) else { continue }
                let key = HigherTaxon.key(rank, value)
                counts[key, default: (rank, value, animal.group, 0, animal.id)].count += 1
            }
        }
        return counts.values.compactMap { entry -> GroupMatch? in
            let taxon = library.higherTaxon(entry.rank, entry.value)
            let names = [entry.value, taxon?.localName, taxon?.englishName].compactMap { $0 }
            guard names.contains(where: { $0.localizedStandardContains(query) }) else { return nil }
            return GroupMatch(rank: entry.rank, value: entry.value, taxon: taxon, group: entry.group, count: entry.count,
                              representativeID: entry.representativeID)
        }
        .sorted { $0.count > $1.count }
    }

    private func searchNode(for match: GroupMatch) -> BrowseNode {
        var base = node
        if base.group == nil { base.group = match.group }
        return base.child(rank: match.rank, value: match.value)
    }
}

/// A row for an animal group, class, order or family.
struct TaxonNodeRow: View {
    enum Icon {
        /// An animal group: the photo of its most observed animal, with the group's symbol as a badge.
        case group(AnimalGroup, photoID: Int?)
        /// A class, order or family: the photo of one of its animals.
        case taxon(Int?, AnimalGroup)
    }

    let title: String
    let subtitle: String?
    let icon: Icon
    let count: Int
    let seenCount: Int?

    var body: some View {
        HStack(spacing: 12) {
            iconView
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text("\(count) species")
                        .foregroundStyle(.secondary)
                    if let seenCount, seenCount > 0 {
                        Text("·").foregroundStyle(.tertiary)
                        CompactLabel(Text("\(seenCount) seen"), systemImage: "checkmark.circle.fill", spacing: 3)
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let seenCount, count > 0, seenCount == count {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityLabel("All seen")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .group(let group, let photoID):
            photo(photoID, group)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: group.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(group.color, in: .circle)
                        .overlay(Circle().strokeBorder(Color(.systemBackground), lineWidth: 2))
                        .offset(x: 5, y: 5)
                }
        case .taxon(let id, let group):
            photo(id, group)
        }
    }

    @ViewBuilder
    private func photo(_ id: Int?, _ group: AnimalGroup) -> some View {
        if let id {
            TaxonPhotoView(taxonID: id, group: group, style: .thumbnail)
        } else {
            RoundedRectangle(cornerRadius: 12)
                .fill(group.color.gradient.opacity(0.25))
                .overlay {
                    Image(systemName: group.symbol).foregroundStyle(group.color)
                }
        }
    }
}

private extension View {
    /// Tapping the title offers to change the region (root level only).
    @ViewBuilder
    func regionTitleMenu(_ changeRegion: (() -> Void)?) -> some View {
        if let changeRegion {
            toolbarTitleMenu {
                Button("Change Region", systemImage: "globe.europe.africa", action: changeRegion)
            }
        } else {
            self
        }
    }
}
