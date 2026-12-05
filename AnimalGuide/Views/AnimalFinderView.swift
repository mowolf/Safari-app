import SwiftUI
import SwiftData

/// Navigation value that opens the animal finder for the selected regions, optionally
/// pre-filled with the features of an animal ("Find Similar Animals").
struct FinderDestination: Hashable {
    var initialCriteria: FinderCriteria?
    /// Name of the animal the criteria come from, shown as the title.
    var similarTo: String?
}

/// Navigation value for the finder's result list.
struct FinderResultsDestination: Hashable {
    let criteria: FinderCriteria
}

/// "Find my animal": pick what you remember about an animal you saw (group, size,
/// colours, pattern, landscape, where it was, time of day) and the animals of the
/// selected regions are narrowed down and ranked.
struct AnimalFinderView: View {
    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(SeenStore.self) private var seenStore
    @AppStorage("hideSeen") private var hideSeen = false
    @AppStorage("onlyNamed") private var onlyNamed = false
    @State private var criteria: FinderCriteria
    private let similarTo: String?
    /// Shown as the Identify tab: the tab bar stays visible.
    private let isTab: Bool
    @State private var isPickingOnMap = false
    @State private var isLocating = false
    @State private var locationError: String?
    @State private var locationTask: Task<Void, Never>?
    /// The overview's location filter is taken over once, so removing it here sticks.
    @State private var didAdoptCatalogLocation = false
    /// What choosing each option would do, worked out in the background after each change.
    @State private var preview: FinderPreview?

    /// Range maps are coarse (cells of ~40 km), so a sighting counts within ~30 km of a range.
    static let locationTolerance = 0.3

    init(initialCriteria: FinderCriteria? = nil, similarTo: String? = nil, isTab: Bool = false) {
        _criteria = State(initialValue: initialCriteria ?? FinderCriteria())
        self.similarTo = similarTo
        self.isTab = isTab
        // A similar-animals search starts from the animal, not from the overview's location.
        _didAdoptCatalogLocation = State(initialValue: initialCriteria != nil)
    }

    var body: some View {
        let hidden = hideSeen ? seenStore.ids : []
        let animals = catalog.animals.filter { !hidden.contains($0.id) && (!onlyNamed || $0.hasCommonName) }
        let results = catalog.traitsLoaded
            ? AnimalFinder(criteria: criteria).results(for: animals, traits: catalog.traits) : []
        let groupCounts = Dictionary(grouping: catalog.animals, by: \.group).mapValues(\.count)
        let groups = AnimalGroup.allCases.filter { groupCounts[$0, default: 0] > 0 }

        List {
            Section {
                Group {
                    if let similarTo {
                        Text("Filled in with the features of \(similarTo). Animals that live in \(catalog.displayName) are ranked by how well they match; change or remove features to widen the search.")
                    } else {
                        Text("Choose what you remember about the animal. Animals that live in \(catalog.displayName) are ranked by how well they match; you can skip anything you're unsure about.")
                    }
                }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }

            locationSection

            tileSection("Animal Group", columns: 3, items: groups) { group in
                FinderTile(title: group.title, symbol: group.symbol, tint: group.color, style: .large,
                           isSelected: criteria.group == group, effect: preview?.effects[.group(group)]) {
                    criteria = FinderOption.group(group).toggled(in: criteria)
                }
            } footer: {
                if preview != nil {
                    Text("Numbers show how many animals would match every chosen feature. Choices that would not change the matches are dimmed.")
                }
            }

            sizeSection

            Section("Colours") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 14) {
                    ForEach(AnimalColor.allCases) { color in
                        ColorSwatchButton(color: color, isSelected: criteria.colors.contains(color),
                                          effect: preview?.effects[.color(color)]) {
                            criteria.colors.formSymmetricDifference([color])
                        }
                    }
                }
                .padding(.vertical, 8)
            }

            tileSection("Pattern", columns: 2, items: AnimalPattern.allCases) { pattern in
                FinderTile(title: pattern.title, symbol: pattern.symbol,
                           isSelected: criteria.patterns.contains(pattern), effect: preview?.effects[.pattern(pattern)]) {
                    criteria.patterns.formSymmetricDifference([pattern])
                }
            }

            tileSection("Landscape", columns: 2, items: Landscape.allCases) { landscape in
                FinderTile(title: landscape.title, symbol: landscape.symbol,
                           isSelected: criteria.landscapes.contains(landscape),
                           effect: preview?.effects[.landscape(landscape)]) {
                    criteria.landscapes.formSymmetricDifference([landscape])
                }
            }

            tileSection("Where Was It?", columns: 2, items: [Lifestyle.ground, .trees, .water, .air]) { lifestyle in
                FinderTile(title: lifestyle.title, symbol: lifestyle.symbol,
                           isSelected: criteria.lifestyle.contains(lifestyle),
                           effect: preview?.effects[.lifestyle(lifestyle)]) {
                    criteria.lifestyle.formSymmetricDifference([lifestyle])
                }
            }

            tileSection("Time of Day", columns: 3, items: Activity.allCases) { activity in
                FinderTile(title: activity.title, symbol: activity.symbol, style: .large,
                           isSelected: criteria.activity.contains(activity),
                           effect: preview?.effects[.activity(activity)]) {
                    criteria.activity.formSymmetricDifference([activity])
                }
            }
        }
        .navigationTitle(similarTo.map { String(localized: "Similar to \($0)") } ?? String(localized: "Identify an Animal"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isTab ? .automatic : .hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    withAnimation { criteria = FinderCriteria() }
                }
                .disabled(criteria.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            NavigationLink(value: FinderResultsDestination(criteria: criteria)) {
                Group {
                    if catalog.traitsLoaded {
                        // The same count as the tiles: animals that match every feature.
                        // A similar-animals search ranks all of them as one list.
                        let matches = criteria.relatedTo != nil ? results.count : results.filter(\.isConfirmed).count
                        if criteria.isEmpty {
                            Text(String(localized: "Show All \(results.count) Animals"))
                        } else if matches > 0 {
                            Text(String(localized: "Show \(matches) Matches"))
                        } else {
                            Text(String(localized: "Show \(results.count) Possible Matches"))
                        }
                    } else {
                        ProgressView()
                    }
                }
                .font(.headline)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .disabled(!catalog.traitsLoaded || results.isEmpty)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .sensoryFeedback(.selection, trigger: criteria)
        .task(id: PreviewInput(criteria: criteria, traitsLoaded: catalog.traitsLoaded,
                               animalCount: animals.count, hidden: hidden, onlyNamed: onlyNamed)) {
            guard catalog.traitsLoaded else { return }
            let options: [FinderOption] = groups.map { .group($0) }
                + AnimalColor.allCases.map { .color($0) }
                + AnimalPattern.allCases.map { .pattern($0) }
                + Landscape.allCases.map { .landscape($0) }
                + [Lifestyle.ground, .trees, .water, .air].map { .lifestyle($0) }
                + Activity.allCases.map { .activity($0) }
            let criteria = criteria
            let traits = catalog.traits
            let result = await Task.detached(priority: .userInitiated) {
                FinderPreview(criteria: criteria, options: options, animals: animals, traits: traits)
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { preview = result }
        }
        .sheet(isPresented: $isPickingOnMap) {
            NavigationStack {
                MapLocationPicker(point: Binding(
                    get: { criteria.location?.point },
                    set: { point in if let point { setLocation { point } } }
                ))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { isPickingOnMap = false }
                    }
                }
            }
        }
        .task {
            // Start from the location filter of the region overview, if one is set. Its
            // animals were matched with a smaller tolerance, so match them again.
            if !didAdoptCatalogLocation {
                didAdoptCatalogLocation = true
                if let point = catalog.locationFilter?.point { setLocation { point } }
            }
            await catalog.loadTraits()
        }
    }

    private struct PreviewInput: Equatable {
        let criteria: FinderCriteria
        let traitsLoaded: Bool
        let animalCount: Int
        let hidden: Set<Int>
        let onlyNamed: Bool
    }

    // MARK: Sections

    /// A grid of selectable tiles directly on the background, without a card around it.
    private func tileSection<Item: Hashable, Tile: View, Footer: View>(
        _ title: LocalizedStringKey, columns: Int, items: [Item], @ViewBuilder tile: @escaping (Item) -> Tile,
        @ViewBuilder footer: () -> Footer = { EmptyView() }
    ) -> some View {
        let footer = footer()
        return Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(items, id: \.self) { item in tile(item) }
            }
            // A small inset keeps the outer tiles' corners inside the section's larger
            // rounded corners, which would otherwise clip them.
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            .listRowBackground(Color.clear)
        } header: {
            Text(title)
        } footer: {
            footer
        }
    }

    /// One size class on a slider, with small and large group icons at its ends.
    private var sizeSection: some View {
        let size = criteria.sizes.min()
        let symbol = criteria.group?.symbol ?? "pawprint.fill"
        let tint = criteria.group?.color ?? .accentColor
        return Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(size?.title ?? String(localized: "Any Size"))
                            .font(.headline)
                            .contentTransition(.interpolate)
                        Text(size.flatMap { $0.example(for: criteria.group) }
                             ?? String(localized: "Move the slider to choose a size."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if size != nil {
                        Button("Any Size", systemImage: "xmark.circle.fill") {
                            withAnimation { criteria.sizes = [] }
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.borderless)
                    }
                }
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.footnote)
                        .accessibilityHidden(true)
                    Slider(value: Binding(
                        get: { Double((size ?? .medium).rawValue) },
                        set: { value in
                            if let picked = SizeClass(rawValue: Int(value.rounded())) { criteria.sizes = [picked] }
                        }
                    ), in: 0...Double(SizeClass.allCases.count - 1), step: 1)
                    .tint(size == nil ? .gray : tint)
                    .accessibilityLabel(Text("Size"))
                    .accessibilityValue(Text(size?.title ?? String(localized: "Any Size")))
                    Image(systemName: symbol)
                        .font(.title)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(size == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
            }
            .padding(.vertical, 6)
        } header: {
            Text("Size")
        } footer: {
            if criteria.group == nil {
                Text("Sizes are relative to the animal group: a large bird is duck-sized, a large insect is a big beetle.")
            }
        }
    }

    // MARK: Sighting location

    @ViewBuilder
    private var locationSection: some View {
        Section {
            if let location = criteria.location {
                HStack(spacing: 12) {
                    SightingMapPreview(point: location.point)
                        .frame(width: 72, height: 72)
                        .clipShape(.rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.title)
                            .font(.headline)
                            .lineLimit(2)
                        Text(String(localized: "\(location.taxonIDs.count) animals with a range map here"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Remove Location", systemImage: "xmark.circle.fill") {
                        withAnimation { criteria.location = nil }
                    }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
                }
            }
            if isLocating {
                HStack {
                    Text("Finding animals…")
                        .foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            } else {
                Button {
                    setLocation { try await LocationLookup.currentPosition() }
                } label: {
                    Label("Current Location", systemImage: "location.fill")
                }
                Button {
                    isPickingOnMap = true
                } label: {
                    Label(criteria.location == nil ? LocalizedStringKey("Choose on Map") : "Change on Map", systemImage: "map")
                }
            }
            if let locationError {
                Text(locationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Sighting Location")
        } footer: {
            Text("Only animals whose range map includes this place are matched. Animals without a range map stay in the list as possible matches.")
        }
    }

    private func setLocation(_ position: @escaping @MainActor () async throws -> GeoPoint) {
        locationTask?.cancel()
        isLocating = true
        locationError = nil
        locationTask = Task {
            do {
                let point = try await position()
                let match = try await library.locationMatch(at: point, among: Set(catalog.animals.map(\.id)),
                                                            tolerance: Self.locationTolerance)
                try Task.checkCancellation()
                withAnimation { criteria.location = match }
            } catch is CancellationError {
                return
            } catch {
                locationError = error.localizedDescription
            }
            isLocating = false
        }
    }
}

/// Ranked animals for the chosen features.
struct AnimalFinderResultsView: View {
    enum SortOrder: String, SortOption {
        case bestMatch, name, scientificName, taxonomy
        var id: String { rawValue }
        var title: String {
            switch self {
            case .bestMatch: String(localized: "Best Match")
            case .name: String(localized: "Common Name")
            case .scientificName: String(localized: "Scientific Name")
            case .taxonomy: String(localized: "Taxonomy")
            }
        }
    }

    let criteria: FinderCriteria

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Environment(SeenStore.self) private var seenStore
    @Query private var tags: [AnimalTag]
    @State private var pendingUnmark: Animal?
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.list
    // Shared with the species lists.
    @AppStorage("hideSeen") private var hideSeen = false
    @AppStorage("onlyNamed") private var onlyNamed = false
    @AppStorage("finderSortOrder") private var sortOrder = SortOrder.bestMatch
    @State private var isShowingFilters = false
    /// Animals seen when the list appeared (see `AnimalListView`).
    @State private var hiddenSeen: Set<Int>?

    private static let pageSize = 300
    @State private var visibleLimit = AnimalFinderResultsView.pageSize

    private var isFiltering: Bool { hideSeen || onlyNamed }

    private var activeFilters: [ActiveFilter] {
        var filters: [ActiveFilter] = []
        if hideSeen { filters.append(.hideSeen { hideSeen = false }) }
        if onlyNamed { filters.append(.onlyNamed { onlyNamed = false }) }
        return filters
    }

    private func clearFilters() {
        withAnimation {
            hideSeen = false
            onlyNamed = false
        }
    }

    /// The results left by the filters, in the chosen order (the finder's ranking by default).
    private func arranged(_ results: [AnimalFinder.Result]) -> [AnimalFinder.Result] {
        // Only reads the life list (and redraws with it) before `hiddenSeen` is taken.
        let hidden = hideSeen ? (hiddenSeen ?? seenStore.ids) : []
        let filtered = results.filter {
            !hidden.contains($0.animal.id) && (!onlyNamed || $0.animal.hasCommonName)
        }
        switch sortOrder {
        case .bestMatch, .taxonomy:
            // Sections by taxonomy keep the ranking inside each family.
            return filtered
        case .name:
            return filtered.sorted {
                $0.animal.displayName.localizedStandardCompare($1.animal.displayName) == .orderedAscending
            }
        case .scientificName:
            return filtered.sorted { $0.animal.scientificName < $1.animal.scientificName }
        }
    }

    var body: some View {
        let tagsByTaxon = tags.byTaxon()
        let allResults = catalog.traitsLoaded
            ? AnimalFinder(criteria: criteria).results(for: catalog.animals, traits: catalog.traits) : []
        let results = arranged(allResults)
        // A similar-animals search is one ranking, without a split into best and possible.
        let isSimilar = criteria.relatedTo != nil
        let confirmed = isSimilar ? results : results.filter(\.isConfirmed)
        let possible = isSimilar ? [] : results.filter { !$0.isConfirmed }
        let shownConfirmed = confirmed.prefix(visibleLimit)
        let shownPossible = possible.prefix(visibleLimit - shownConfirmed.count)
        let shown = Array(shownConfirmed + shownPossible)
        // Sorted by taxonomy: one section per family, like "Mammals – Rodents – Squirrels".
        let taxonomySections = sortOrder == .taxonomy ? TaxonomySection.sections(shown, animal: \.animal) : nil
        let sequence = AnimalSequence((taxonomySections.map { $0.flatMap(\.items) } ?? shown).map(\.animal))

        List {
            if !activeFilters.isEmpty {
                Section {
                    ActiveFiltersRow(filters: activeFilters, clearAll: clearFilters)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            if let taxonomySections {
                ForEach(taxonomySections) { section in
                    Section(library.taxonomyTitle(section)) {
                        rows(section.items[...], tagsByTaxon: tagsByTaxon, sequence: sequence)
                    }
                }
            } else if !confirmed.isEmpty {
                Section {
                    rows(shownConfirmed, tagsByTaxon: tagsByTaxon, sequence: sequence)
                } header: {
                    Text(isSimilar ? LocalizedStringKey("Most Similar")
                         : criteria.featureCount == 0 ? "Animals" : "Best Matches")
                }
            }
            if taxonomySections == nil && !shownPossible.isEmpty {
                Section {
                    rows(shownPossible, tagsByTaxon: tagsByTaxon, sequence: sequence)
                } header: {
                    Text("Possible Matches")
                }
            }
            if shown.count < results.count {
                Section {
                    Button {
                        visibleLimit += Self.pageSize
                    } label: {
                        Label("Show More Animals", systemImage: "plus.circle")
                    }
                } footer: {
                    Text("Showing \(shown.count) of \(results.count) animals.")
                }
            }
        }
        .overlay {
            if !catalog.traitsLoaded {
                ProgressView()
            } else if results.isEmpty && !allResults.isEmpty {
                ContentUnavailableView {
                    Label("No Animals", systemImage: "pawprint")
                } description: {
                    Text("No animals match the current filters.")
                } actions: {
                    Button("Clear All Filters", action: clearFilters)
                }
            } else if results.isEmpty {
                ContentUnavailableView("No Matching Animals", systemImage: "binoculars",
                                       description: Text("Try fewer features or a neighbouring size."))
            }
        }
        .navigationTitle(title(results: results, confirmed: confirmed))
        .navigationBarTitleDisplayMode(.inline)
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
            if let related = criteria.relatedTo {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: FinderDestination(initialCriteria: criteria, similarTo: related.displayName)) {
                        Label("Adjust Features", systemImage: "slider.horizontal.3")
                    }
                }
            }
        }
        .task { await catalog.loadTraits() }
        .onAppear { hiddenSeen = seenStore.ids }
        .onChange(of: hideSeen) {
            hiddenSeen = seenStore.ids
            visibleLimit = Self.pageSize
        }
        .onChange(of: onlyNamed) { visibleLimit = Self.pageSize }
        .onChange(of: sortOrder) { visibleLimit = Self.pageSize }
        .toolbar(.hidden, for: .tabBar)
        .unmarkSeenConfirmation($pendingUnmark)
        .sheet(isPresented: $isShowingFilters) {
            AnimalFilterSheet(hideSeen: $hideSeen,
                              onlyNamed: $onlyNamed,
                              resultCount: results.count,
                              isFiltering: isFiltering,
                              clearAll: clearFilters)
        }
    }

    private func title(results: [AnimalFinder.Result], confirmed: [AnimalFinder.Result]) -> String {
        if let related = criteria.relatedTo { return String(localized: "Similar to \(related.displayName)") }
        return confirmed.isEmpty || criteria.featureCount == 0
            ? String(localized: "\(results.count) animals")
            : String(localized: "\(confirmed.count) best matches")
    }

    private func rows(_ results: ArraySlice<AnimalFinder.Result>,
                      tagsByTaxon: [Int: [AnimalTag]], sequence: AnimalSequence) -> some View {
        ForEach(results) { result in
            let animal = result.animal
            let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
            let page = AnimalPage(sequence: sequence, taxonID: animal.id)
            SeenReader(taxonID: animal.id) { isSeen in
                if layout == .cards {
                    AnimalCard(taxonID: animal.id, group: animal.group, title: animal.displayName,
                               subtitle: animal.hasCommonName ? animal.scientificName : nil,
                               isSeen: isSeen, animal: animal) {
                        AnimalCardDetails(animal: animal, showsGroup: criteria.group == nil,
                                          isEndemic: catalog.isEndemic(animal), tags: tagsByTaxon[animal.id] ?? [])
                        if let traits = catalog.traits[animal.id] {
                            TraitSummaryLine(animal: animal, traits: traits)
                        }
                    }
                    .animalCardRow(value: page)
                    .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                } else {
                    NavigationLink(value: page) {
                        VStack(alignment: .leading, spacing: 6) {
                            AnimalRow(animal: animal,
                                      isSeen: isSeen,
                                      showsGroup: criteria.group == nil,
                                      isEndemic: catalog.isEndemic(animal),
                                      tags: tagsByTaxon[animal.id] ?? [],
                                      onToggleSeen: toggle)
                            if let traits = catalog.traits[animal.id] {
                                TraitSummaryLine(animal: animal, traits: traits)
                                    .padding(.leading, 68)
                            }
                        }
                    }
                    .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                }
            }
        }
    }
}

/// One line of size and colour swatches under a finder result.
private struct TraitSummaryLine: View {
    let animal: Animal
    let traits: AnimalTraits

    var body: some View {
        HStack(spacing: 8) {
            if let size = traits.sizeClass(for: animal.group) {
                Text(size.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !traits.colors.isEmpty {
                HStack(spacing: 3) {
                    ForEach(traits.colors, id: \.self) { color in
                        Circle()
                            .fill(color.swatch)
                            .overlay(Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 0.5))
                            .frame(width: 12, height: 12)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(traits.colors.map(\.title).formatted(.list(type: .and)))
            }
            ForEach(traits.patterns.prefix(2), id: \.self) { pattern in
                Image(systemName: pattern.symbol)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(pattern.title)
            }
        }
    }
}

// MARK: - Selection controls

/// A selectable tile: a big icon above its title (`.large`) or an icon beside it (`.compact`).
private struct FinderTile: View {
    enum Style { case large, compact }

    let title: String
    let symbol: String
    var tint: Color = .accentColor
    var style: Style = .compact
    let isSelected: Bool
    /// What choosing the tile would do; nil while selected or not worked out yet.
    var effect: FinderPreview.Effect? = nil
    let toggle: () -> Void

    private var isUseless: Bool { !isSelected && effect?.isUseless == true }

    var body: some View {
        Button {
            withAnimation(.snappy) { toggle() }
        } label: {
            Group {
                switch style {
                case .large:
                    VStack(spacing: 8) {
                        Image(systemName: symbol)
                            .font(.title2)
                            .foregroundStyle(isSelected ? .white : tint)
                            .frame(width: 48, height: 48)
                            .background(isSelected ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.18)),
                                        in: .rect(cornerRadius: 14))
                        Text(title)
                            .font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2, reservesSpace: true)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if let effect, !isSelected {
                            MatchCount(count: effect.confirmed)
                                .padding(8)
                        }
                    }
                case .compact:
                    HStack(spacing: 10) {
                        Image(systemName: symbol)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(tint)
                            .frame(width: 28)
                        Text(title)
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let effect, !isSelected {
                            MatchCount(count: effect.confirmed)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 56)
                }
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(.primary)
            .background(isSelected ? AnyShapeStyle(tint.opacity(0.2)) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                        in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(isSelected ? tint : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 18))
            .opacity(isUseless ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isUseless)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(effect.map { Text(String(localized: "\($0.confirmed) matches")) } ?? Text(verbatim: ""))
    }
}

/// How many animals would match with an option chosen, shown on finder tiles.
private struct MatchCount: View {
    let count: Int

    var body: some View {
        Text(count, format: .number)
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .contentTransition(.numericText(value: Double(count)))
            .accessibilityHidden(true)
    }
}

/// A round colour swatch with its name; a check mark when selected.
private struct ColorSwatchButton: View {
    let color: AnimalColor
    let isSelected: Bool
    var effect: FinderPreview.Effect? = nil
    let toggle: () -> Void

    private var isUseless: Bool { !isSelected && effect?.isUseless == true }

    var body: some View {
        Button {
            withAnimation(.snappy) { toggle() }
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(color.swatch)
                    .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.headline.weight(.bold))
                                .foregroundStyle([AnimalColor.white, .yellow, .pink, .orange].contains(color) ? .black : .white)
                        }
                    }
                    .padding(3)
                    .overlay(Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5))
                    .frame(width: 50, height: 50)
                Text(color.title)
                    .font(.caption)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                // Keeps its line while selected, so the swatches don't jump.
                MatchCount(count: effect?.confirmed ?? 0)
                    .opacity(effect != nil && !isSelected ? 1 : 0)
            }
            .contentShape(.rect)
            .opacity(isUseless ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isUseless)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(color.title)
        .accessibilityValue(effect.map { Text(String(localized: "\($0.confirmed) matches")) } ?? Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
