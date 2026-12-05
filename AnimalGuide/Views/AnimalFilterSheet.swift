import SwiftUI
import SwiftData

// Every animal list uses the same controls: a list/cards switch, a Sort menu and a
// Filter button that opens `AnimalFilterSheet`. Filters that are on show above the list
// as removable chips (`ActiveFiltersRow`).

// MARK: - Sort

/// A list's sort orders.
protocol SortOption: CaseIterable, Identifiable, Hashable where AllCases: RandomAccessCollection {
    var title: String { get }
}

/// Toolbar menu to choose a list's sort order; the current one is checked.
struct SortMenu<Option: SortOption>: View {
    @Binding var selection: Option
    var options = Array(Option.allCases)

    var body: some View {
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort By", selection: $selection) {
                ForEach(options) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }
}

// MARK: - Filter button

/// Toolbar button that opens the filter sheet; its icon is filled while a filter is on.
struct FilterButton: View {
    let isFiltering: Bool
    let action: () -> Void

    var body: some View {
        Button("Filter", systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill"
                                                    : "line.3.horizontal.decrease", action: action)
    }
}

// MARK: - Active filters

/// A filter that is on, shown as a removable chip above a list.
struct ActiveFilter: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var color: Color = .accentColor
    let remove: () -> Void
}

extension ActiveFilter {
    static func habitat(_ habitat: HabitatFilter, remove: @escaping () -> Void) -> ActiveFilter {
        ActiveFilter(id: "habitat", title: habitat.title, symbol: habitat.symbol, color: .habitat, remove: remove)
    }

    static func tag(_ tag: AnimalTag, remove: @escaping () -> Void) -> ActiveFilter {
        ActiveFilter(id: "tag", title: tag.name, symbol: tag.symbol, color: tag.color.color, remove: remove)
    }

    static func hideSeen(remove: @escaping () -> Void) -> ActiveFilter {
        ActiveFilter(id: "seen", title: String(localized: "Not seen"), symbol: "eye.slash", remove: remove)
    }

    static func onlyNamed(remove: @escaping () -> Void) -> ActiveFilter {
        ActiveFilter(id: "named", title: String(localized: "With common name"), symbol: "character.bubble",
                     remove: remove)
    }

    /// The catalog's endemic and location filters.
    @MainActor
    static func region(_ catalog: RegionCatalog) -> [ActiveFilter] {
        var filters: [ActiveFilter] = []
        if catalog.endemicOnly {
            filters.append(ActiveFilter(id: "endemic", title: String(localized: "Endemic"), symbol: "star.fill",
                                        color: .endemic) { catalog.endemicOnly = false })
        }
        if let location = catalog.locationFilter {
            filters.append(ActiveFilter(id: "location", title: location.title, symbol: "mappin.and.ellipse",
                                        color: .accentColor) { catalog.clearLocationFilter() })
        }
        let traits = catalog.traitFilters
        func add<Value>(_ value: Value?, key: WritableKeyPath<BrowseTraitFilters, Value?>,
                        id: String, title: (Value) -> String, symbol: String) {
            guard let value else { return }
            filters.append(ActiveFilter(id: id, title: title(value), symbol: symbol, color: .habitat) {
                catalog.traitFilters[keyPath: key] = nil
            })
        }
        add(traits.habitat, key: \.habitat, id: "habitat", title: { $0.title }, symbol: traits.habitat?.symbol ?? "tree")
        add(traits.biome, key: \.biome, id: "biome", title: { $0.title }, symbol: "globe")
        add(traits.activity, key: \.activity, id: "activity", title: { $0.title }, symbol: traits.activity?.symbol ?? "sun.max")
        add(traits.colour, key: \.colour, id: "colour", title: { $0.title }, symbol: "paintpalette")
        add(traits.pattern, key: \.pattern, id: "pattern", title: { $0.title }, symbol: traits.pattern?.symbol ?? "circle.grid.3x3")
        add(traits.lifestyle, key: \.lifestyle, id: "lifestyle", title: { $0.title }, symbol: traits.lifestyle?.symbol ?? "pawprint")
        add(traits.size, key: \.size, id: "size", title: { $0.title }, symbol: "ruler")
        return filters
    }
}

/// The active filters as removable chips, with Clear All when there is more than one.
/// Used as a full-width list row (no insets, background or separator).
struct ActiveFiltersRow: View {
    let filters: [ActiveFilter]
    /// Show Clear All even for a single chip (another filter is on elsewhere, e.g. the group chips).
    var alwaysShowsClearAll = false
    let clearAll: () -> Void

    var body: some View {
        if !filters.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(filters) { filter in
                        ActiveFilterChip(title: filter.title, symbol: filter.symbol, color: filter.color) {
                            withAnimation { filter.remove() }
                        }
                    }
                    if filters.count > 1 || alwaysShowsClearAll {
                        Button("Clear All", action: clearAll)
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// One active filter above a list, removed with a tap.
struct ActiveFilterChip: View {
    let title: String
    let symbol: String
    var color: Color = .accentColor
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .imageScale(.small)
                Text(title)
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .opacity(0.7)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Remove filter \(title)"))
    }
}

// MARK: - Filter sheet

/// Every filter of a list in one sheet. Each list passes the sections it supports:
/// group, habitat, tag, where the animals live and what to show. Changes apply at once;
/// the bottom button shows the resulting count.
struct AnimalFilterSheet: View {
    var groups: (counts: [AnimalGroup: Int], selection: Binding<AnimalGroup?>)?
    var showsTraitFilters = false
    var tags: (tags: [AnimalTag], counts: [PersistentIdentifier: Int], selection: Binding<AnimalTag?>)?
    /// The catalog's endemic and location filters.
    var showsRegionFilters = false
    /// Offers to change the selected countries or regions (Explore's top level).
    var changeRegion: (() -> Void)?
    var hideSeen: Binding<Bool>?
    var onlyNamed: Binding<Bool>?
    let resultCount: Int
    let isFiltering: Bool
    let clearAll: () -> Void

    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let groups {
                    Section("Animal Group") {
                        FlowLayout(spacing: 8) {
                            ForEach(AnimalGroup.allCases.filter {
                                groups.counts[$0, default: 0] > 0 || groups.selection.wrappedValue == $0
                            }) { group in
                                FilterChip(title: group.title, symbol: group.symbol,
                                           count: groups.counts[group, default: 0], color: group.color,
                                           isSelected: groups.selection.wrappedValue == group) {
                                    withAnimation(.snappy) {
                                        groups.selection.wrappedValue = groups.selection.wrappedValue == group ? nil : group
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if showsTraitFilters, let catalog {
                    if catalog.traitsLoaded {
                        BrowseTraitFilterFields(selection: Bindable(catalog).traitFilters)
                    } else {
                        Section("Animal Characteristics") {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }
                }

                if let tags, !tags.tags.isEmpty {
                    Section("Tag") {
                        FlowLayout(spacing: 8) {
                            ForEach(tags.tags) { tag in
                                FilterChip(title: tag.name, symbol: tag.symbol,
                                           count: tags.counts[tag.persistentModelID, default: 0],
                                           color: tag.color.color, isSelected: tags.selection.wrappedValue == tag) {
                                    withAnimation(.snappy) {
                                        tags.selection.wrappedValue = tags.selection.wrappedValue == tag ? nil : tag
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if showsRegionFilters, let catalog {
                    Section("Where") {
                        if let changeRegion {
                            Button {
                                changeRegion()
                                dismiss()
                            } label: {
                                LabeledContent {
                                    Text(catalog.displayName)
                                        .lineLimit(1)
                                } label: {
                                    Label("Region", systemImage: "globe.europe.africa")
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                        Toggle(isOn: Bindable(catalog).endemicOnly) {
                            Label("Endemic to \(catalog.displayName)", systemImage: "star")
                            Text(catalog.endemicCount == 0
                                 ? String(localized: "No animals live only here")
                                 : String(localized: "\(catalog.endemicCount) animals live nowhere else"))
                        }
                        .disabled(catalog.endemicCount == 0 && !catalog.endemicOnly)
                        LocationFilterRow()
                    }
                }

                if hideSeen != nil || onlyNamed != nil {
                    Section("Show") {
                        if let hideSeen {
                            Toggle("Hide Seen Animals", systemImage: "eye.slash", isOn: hideSeen)
                        }
                        if let onlyNamed {
                            Toggle("Only With Common Names", systemImage: "character.bubble", isOn: onlyNamed)
                        }
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset", action: clearAll)
                        .disabled(!isFiltering)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text("Show \(resultCount) Animals")
                        .font(.headline)
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        }
        .task {
            if showsTraitFilters { await catalog?.loadTraits() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}


private struct BrowseTraitFilterFields: View {
    @Binding var selection: BrowseTraitFilters

    var body: some View {
        Section {
            picker("Habitat", HabitatFilter.allCases, $selection.habitat) { $0.title }
            picker("Biome", Biome.allCases, $selection.biome) { $0.title }
            picker("Time of Day", Activity.allCases, $selection.activity) { $0.title }
            picker("Colour", AnimalColor.allCases, $selection.colour) { $0.title }
            picker("Pattern", AnimalPattern.allCases, $selection.pattern) { $0.title }
            picker("Where It Lives", Lifestyle.allCases, $selection.lifestyle) { $0.title }
            picker("Size", SizeClass.allCases, $selection.size) { $0.title }
        } header: {
            Text("Animal Characteristics")
        } footer: {
            Text("Only animals with known matching characteristics are shown.")
        }
    }

    private func picker<Value: Hashable>(_ label: LocalizedStringKey, _ values: [Value],
                                         _ selection: Binding<Value?>, title: @escaping (Value) -> String) -> some View {
        Picker(label, selection: selection) {
            Text("Any").tag(nil as Value?)
            ForEach(values, id: \.self) { value in
                Text(title(value)).tag(Optional(value))
            }
        }
    }
}
