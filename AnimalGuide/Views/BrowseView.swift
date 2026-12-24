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
    @Environment(\.kingdom) private var kingdom
    @Environment(SeenStore.self) private var seenStore
    @State private var isShowingFilters = false
    /// Set by the filter sheet's region row; the picker opens once the sheet is gone.
    @State private var changesRegionAfterFilters = false

    private var isRoot: Bool { node == .root }
    private var title: String { isRoot ? catalog.displayName : library.title(for: node) }

    var body: some View {
        let animals = catalog.animals(in: node)

        List {
            if isRoot {
                Section {
                    KingdomPicker()
                }
                .listSectionSpacing(8)
            }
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
            } else if let level = catalog.nextLevel(for: node) {
                levelSection(level, seen: seen)
            }
        }
        .overlay {
            if catalog.isLoading || catalog.isLoadingTraitFilters {
                ProgressView()
            } else if animals.isEmpty && !catalog.searchQuery.isEmpty {
                ContentUnavailableView.search(text: catalog.searchQuery)
            } else if animals.isEmpty && !catalog.traitFilters.isEmpty {
                ContentUnavailableView {
                    Label(kingdom.key("No Animals", "No Plants"), systemImage: kingdom == .plants ? "leaf" : "pawprint")
                } description: {
                    Text(kingdom.key("No animals match the current filters.", "No plants match the current filters."))
                } actions: {
                    Button("Clear All Filters", action: clearFilters)
                }
            } else if animals.isEmpty && catalog.locationFilter != nil {
                ContentUnavailableView {
                    Label(kingdom.key("No Animals Here", "No Plants Here"), systemImage: "mappin.slash")
                } description: {
                    Text(kingdom.key("None of these animals live at this place.", "None of these plants live at this place."))
                } actions: {
                    Button(kingdom.key("Show All Animals", "Show All Plants")) { catalog.clearLocationFilter() }
                }
            } else if animals.isEmpty && catalog.endemicOnly {
                ContentUnavailableView {
                    Label(kingdom.key("No Endemic Animals", "No Endemic Plants"), systemImage: "star.slash")
                } description: {
                    Text(kingdom.key("None of these animals live only in \(catalog.displayName).", "None of these plants live only in \(catalog.displayName)."))
                } actions: {
                    Button(kingdom.key("Show All Animals", "Show All Plants")) { catalog.endemicOnly = false }
                }
            } else if let error = catalog.loadError {
                ContentUnavailableView(kingdom.key("Could Not Load Animals", "Could Not Load Plants"), systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            }
        }
        .task(id: catalog.traitFilters.isEmpty) {
            if !catalog.traitFilters.isEmpty { await catalog.loadTraits() }
        }
        // Search is a filter like the others: the view stays, its counts and lists narrow down.
        .searchable(text: Bindable(catalog).searchText,
                    prompt: isRoot ? Text(kingdom.key("Search all animals in \(title)", "Search all plants in \(title)")) : Text("Search \(title)"))
        // The title and buttons stay while searching, so filters can be changed too.
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .navigationTitle(title)
        // A small title in the bar, like the life list's.
        .navigationBarTitleDisplayMode(.inline)
        .regionTitleMenu(changeRegion)
        .task(id: catalog.searchText) {
            // The view stays and narrows down to what is typed.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            withAnimation { catalog.applySearchText() }
        }
        .toolbar {
            if changeRegion != nil {
                ToolbarItem(placement: .topBarLeading) {
                    SettingsButton()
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

    private var isFiltering: Bool {
        catalog.endemicOnly || catalog.hideIntroduced || catalog.locationFilter != nil || !catalog.traitFilters.isEmpty
    }

    private func clearFilters() {
        withAnimation {
            catalog.endemicOnly = false
            catalog.hideIntroduced = false
            catalog.traitFilters = BrowseTraitFilters()
            if catalog.locationFilter != nil { catalog.clearLocationFilter() }
        }
    }

    // MARK: Levels

    private func groupsSection(animals: [Animal], seen: Set<Int>) -> some View {
        // One pass, without copying every animal into per-group arrays.
        var count: [AnimalGroup: Int] = [:]
        var seenCount: [AnimalGroup: Int] = [:]
        var firstID: [AnimalGroup: Int] = [:]
        var trees = 0
        var seenTrees = 0
        var firstTree: Animal?
        for animal in animals {
            count[animal.group, default: 0] += 1
            // `animals` is ordered most observed first.
            if firstID[animal.group] == nil { firstID[animal.group] = animal.id }
            let isSeen = !seen.isEmpty && seen.contains(animal.id)
            if isSeen { seenCount[animal.group, default: 0] += 1 }
            if animal.isTree {
                trees += 1
                if isSeen { seenTrees += 1 }
                if firstTree == nil { firstTree = animal }
            }
        }
        return Group {
            Section(kingdom.key("Animal Groups", "Plant Groups")) {
                nodeRows(AnimalGroup.allCases.filter { count[$0] != nil }) { BrowseNode(group: $0) } label: { group in
                    TaxonNodeRow(title: group.title,
                                 subtitle: nil,
                                 icon: .group(group, photoID: firstID[group]),
                                 count: count[group, default: 0],
                                 seenCount: seenCount[group, default: 0])
                }
            }
            // Growth forms cut across the groups: oaks are flowering plants, pines conifers.
            if let firstTree {
                Section {
                    NavigationLink(value: BrowseNode(growthForm: .trees)) {
                        TaxonNodeRow(title: String(localized: "All Trees"),
                                     subtitle: String(localized: "Broadleaf trees and conifers"),
                                     icon: .group(firstTree.group, photoID: firstTree.id),
                                     count: trees,
                                     seenCount: seenTrees)
                    }
                } header: {
                    Text("Quick Links")
                }
            }
        }
    }

    private func levelSection(_ level: BrowseNode.Level, seen: Set<Int>) -> some View {
        Section(level.rank.pluralTitle) {
            nodeRows(level.children) { node.child(rank: level.rank, value: $0.value) } label: { child in
                let taxon = library.higherTaxon(level.rank, child.value)
                TaxonNodeRow(title: taxon?.displayName ?? child.value ?? String(localized: "Unclassified"),
                             subtitle: taxon?.commonName != nil ? taxon?.scientificName : nil,
                             icon: .taxon(child.animals.first?.id ?? taxon?.id,
                                          node.group ?? child.animals.first?.group ?? .other),
                             count: child.animals.count,
                             seenCount: child.animals.lazy.filter { seen.contains($0.id) }.count)
            }
        }
    }

    /// Rows that open a node, or tiles side by side in a wide window.
    private func nodeRows<Item: Identifiable>(_ items: [Item], node: @escaping (Item) -> BrowseNode,
                                              @ViewBuilder label: @escaping (Item) -> some View) -> some View {
        AdaptiveRows(items: items) { item in
            label(item)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                .opensInStack(node(item))
        } row: { item in
            NavigationLink(value: node(item)) { label(item) }
        }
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
