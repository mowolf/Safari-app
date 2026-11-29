import SwiftUI
import SwiftData

/// Navigation value that opens the animal finder for the selected regions.
struct FinderDestination: Hashable {}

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
    @State private var criteria = FinderCriteria()
    @State private var isPickingOnMap = false
    @State private var isLocating = false
    @State private var locationError: String?
    @State private var locationTask: Task<Void, Never>?
    /// The overview's location filter is taken over once, so removing it here sticks.
    @State private var didAdoptCatalogLocation = false

    /// Range maps are coarse (cells of ~40 km), so a sighting counts within ~30 km of a range.
    static let locationTolerance = 0.3

    var body: some View {
        let animals = catalog.animals
        let results = catalog.traitsLoaded
            ? AnimalFinder(criteria: criteria).results(for: animals, traits: catalog.traits) : []
        let groupCounts = Dictionary(grouping: animals, by: \.group).mapValues(\.count)

        List {
            Section {
                Text("Choose what you remember about the animal. Animals that live in \(catalog.displayName) are ranked by how well they match; you can skip anything you're unsure about.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            locationSection

            Section("Animal Group") {
                FinderChips(AnimalGroup.allCases.filter { groupCounts[$0, default: 0] > 0 },
                            isSelected: { criteria.group == $0 },
                            toggle: { group in
                                criteria.group = criteria.group == group ? nil : group
                            }) { group in
                    FinderChipLabel(title: group.title, symbol: group.symbol)
                }
            }

            Section {
                FinderChips(SizeClass.allCases, isSelected: { criteria.sizes.contains($0) },
                            toggle: { criteria.sizes.formSymmetricDifference([$0]) }) { size in
                    FinderChipLabel(title: size.title, subtitle: size.example(for: criteria.group))
                }
            } header: {
                Text("Size")
            } footer: {
                if criteria.group == nil {
                    Text("Sizes are relative to the animal group: a large bird is duck-sized, a large insect is a big beetle.")
                }
            }

            Section("Colours") {
                FinderChips(AnimalColor.allCases, isSelected: { criteria.colors.contains($0) },
                            toggle: { criteria.colors.formSymmetricDifference([$0]) }) { color in
                    FinderChipLabel(title: color.title, swatch: color.swatch)
                }
            }

            Section("Pattern") {
                FinderChips(AnimalPattern.allCases, isSelected: { criteria.patterns.contains($0) },
                            toggle: { criteria.patterns.formSymmetricDifference([$0]) }) { pattern in
                    FinderChipLabel(title: pattern.title, symbol: pattern.symbol)
                }
            }

            Section("Landscape") {
                FinderChips(Landscape.allCases, isSelected: { criteria.landscapes.contains($0) },
                            toggle: { criteria.landscapes.formSymmetricDifference([$0]) }) { landscape in
                    FinderChipLabel(title: landscape.title, symbol: landscape.symbol)
                }
            }

            Section("Where Was It?") {
                FinderChips([Lifestyle.ground, .trees, .water, .air], isSelected: { criteria.lifestyle.contains($0) },
                            toggle: { criteria.lifestyle.formSymmetricDifference([$0]) }) { lifestyle in
                    FinderChipLabel(title: lifestyle.title, symbol: lifestyle.symbol)
                }
            }

            Section("Time of Day") {
                FinderChips(Activity.allCases, isSelected: { criteria.activity.contains($0) },
                            toggle: { criteria.activity.formSymmetricDifference([$0]) }) { activity in
                    FinderChipLabel(title: activity.title, symbol: activity.symbol)
                }
            }
        }
        .navigationTitle("Identify an Animal")
        .navigationBarTitleDisplayMode(.inline)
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
                        Text(criteria.isEmpty ? String(localized: "Show All \(results.count) Animals")
                                              : String(localized: "Show \(results.count) Matches"))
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
                HStack(spacing: 10) {
                    Button {
                        setLocation { try await LocationLookup.currentPosition() }
                    } label: {
                        Label("Current Location", systemImage: "location.fill")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        isPickingOnMap = true
                    } label: {
                        Label(criteria.location == nil ? LocalizedStringKey("Choose on Map") : "Change on Map", systemImage: "map")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .font(.subheadline.weight(.medium))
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
    let criteria: FinderCriteria

    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]
    @State private var pendingUnmark: Animal?

    private static let limit = 300

    var body: some View {
        let seen = Set(seenRecords.map(\.taxonID))
        let results = AnimalFinder(criteria: criteria).results(for: catalog.animals, traits: catalog.traits)
        let confirmed = results.filter(\.isConfirmed)
        let possible = results.filter { !$0.isConfirmed }
        let shownPossible = possible.prefix(max(0, Self.limit - confirmed.count))

        List {
            if !confirmed.isEmpty {
                Section {
                    rows(confirmed.prefix(Self.limit), seen: seen)
                } header: {
                    Text(criteria.featureCount == 0 ? LocalizedStringKey("Animals") : "Best Matches")
                }
            }
            if !shownPossible.isEmpty {
                Section {
                    rows(shownPossible, seen: seen)
                } header: {
                    Text("Possible Matches")
                } footer: {
                    if results.count > Self.limit {
                        Text("Showing \(Self.limit) of \(results.count) animals. Choose more features to narrow the list.")
                    }
                }
            }
        }
        .overlay {
            if results.isEmpty {
                ContentUnavailableView("No Matching Animals", systemImage: "binoculars",
                                       description: Text("Try fewer features or a neighbouring size."))
            }
        }
        .navigationTitle(confirmed.isEmpty || criteria.featureCount == 0
                         ? String(localized: "\(results.count) animals")
                         : String(localized: "\(confirmed.count) best matches"))
        .navigationBarTitleDisplayMode(.inline)
        .unmarkSeenConfirmation($pendingUnmark)
    }

    private func rows(_ results: ArraySlice<AnimalFinder.Result>, seen: Set<Int>) -> some View {
        ForEach(results) { result in
            let animal = result.animal
            let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
            NavigationLink(value: animal) {
                VStack(alignment: .leading, spacing: 6) {
                    AnimalRow(animal: animal,
                              isSeen: seen.contains(animal.id),
                              showsGroup: criteria.group == nil,
                              isEndemic: catalog.isEndemic(animal),
                              onToggleSeen: toggle)
                    if let traits = catalog.traits[animal.id] {
                        TraitSummaryLine(animal: animal, traits: traits)
                            .padding(.leading, 68)
                    }
                }
            }
            .seenActions(for: animal, isSeen: seen.contains(animal.id), toggle: toggle)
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

// MARK: - Chips

/// Wrapping row of toggle chips inside a list section.
private struct FinderChips<Item: Hashable, ChipLabel: View>: View {
    let items: [Item]
    let isSelected: (Item) -> Bool
    let toggle: (Item) -> Void
    let label: (Item) -> ChipLabel

    init(_ items: [Item], isSelected: @escaping (Item) -> Bool, toggle: @escaping (Item) -> Void,
         @ViewBuilder label: @escaping (Item) -> ChipLabel) {
        self.items = items
        self.isSelected = isSelected
        self.toggle = toggle
        self.label = label
    }

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                let selected = isSelected(item)
                Button {
                    withAnimation(.snappy) { toggle(item) }
                } label: {
                    label(item)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary),
                                    in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

private struct FinderChipLabel: View {
    let title: String
    var subtitle: String?
    var symbol: String?
    var swatch: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let swatch {
                Circle()
                    .fill(swatch)
                    .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                    .frame(width: 14, height: 14)
            } else if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .opacity(0.75)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
