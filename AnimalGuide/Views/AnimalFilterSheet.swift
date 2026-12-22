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
        if catalog.hideIntroduced {
            filters.append(ActiveFilter(id: "native", title: String(localized: "Without introduced species"),
                                        symbol: "leaf.arrow.triangle.circlepath") { catalog.hideIntroduced = false })
        }
        if let location = catalog.locationFilter {
            filters.append(ActiveFilter(id: "location", title: location.title, symbol: "mappin.and.ellipse",
                                        color: .accentColor) { catalog.clearLocationFilter() })
        }
        filters += traits(Bindable(catalog).traitFilters)
        return filters
    }

    /// One chip for each chosen feature.
    @MainActor
    static func traits(_ selection: Binding<BrowseTraitFilters>) -> [ActiveFilter] {
        var filters: [ActiveFilter] = []
        let traits = selection.wrappedValue
        if let size = traits.size {
            filters.append(ActiveFilter(id: "size", title: size.title, symbol: "ruler", color: .habitat) {
                selection.wrappedValue.size = nil
            })
        }
        func add<Value: Hashable>(_ key: WritableKeyPath<BrowseTraitFilters, Set<Value>>, order: [Value], id: String,
                                  title: (Value) -> String, symbol: (Value) -> String) {
            for value in order where traits[keyPath: key].contains(value) {
                filters.append(ActiveFilter(id: "\(id).\(value)", title: title(value), symbol: symbol(value),
                                            color: .habitat) {
                    selection.wrappedValue[keyPath: key].remove(value)
                })
            }
        }
        add(\.colors, order: AnimalColor.allCases, id: "colour", title: \.title, symbol: { _ in "paintpalette" })
        add(\.patterns, order: AnimalPattern.allCases, id: "pattern", title: \.title, symbol: \.symbol)
        add(\.landscapes, order: Landscape.allCases, id: "habitat", title: \.title, symbol: \.symbol)
        add(\.lifestyles, order: Lifestyle.filterOptions, id: "lifestyle", title: \.title, symbol: \.symbol)
        add(\.activities, order: Activity.allCases, id: "activity", title: \.title, symbol: \.symbol)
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
                SymbolImage(symbol)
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
    @Environment(\.kingdom) private var kingdom
    var groups: (counts: [AnimalGroup: Int], selection: Binding<AnimalGroup?>)?
    var showsTraitFilters = false
    /// Characteristics filters of a list that is not the region's (tag lists); its traits
    /// are already loaded. Takes the place of the region catalog's filters.
    var traitFilters: Binding<BrowseTraitFilters>?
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
                if showsRegionFilters, let catalog {
                    Section("Where") {
                        LocationFilterRow()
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
                                 ? kingdom.string("No animals live only here", "No plants live only here")
                                 : kingdom.string("\(catalog.endemicCount) animals live nowhere else", "\(catalog.endemicCount) plants live nowhere else"))
                        }
                        .disabled(catalog.endemicCount == 0 && !catalog.endemicOnly)
                        if catalog.introducedCount > 0 || catalog.hideIntroduced {
                            Toggle(isOn: Bindable(catalog).hideIntroduced) {
                                Label(kingdom.key("Hide Introduced Animals", "Hide Introduced Plants"),
                                      systemImage: "leaf.arrow.triangle.circlepath")
                                Text(kingdom.string("\(catalog.introducedCount) animals here were brought by people",
                                                    "\(catalog.introducedCount) plants here were brought by people"))
                            }
                        }
                    }
                }

                if let groups {
                    Section(kingdom.key("Animal Group", "Plant Group")) {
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

                if let traitFilters, kingdom == .animals {
                    TraitFilterSections(selection: traitFilters, group: groups?.selection.wrappedValue)
                } else if showsTraitFilters, kingdom == .animals, let catalog { // plants have no features yet
                    if catalog.traitsLoaded {
                        TraitFilterSections(selection: Bindable(catalog).traitFilters, group: groups?.selection.wrappedValue)
                    } else {
                        Section(kingdom.key("Animal Characteristics", "Plant Characteristics")) {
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

                if hideSeen != nil || onlyNamed != nil {
                    Section("Show") {
                        if let hideSeen {
                            Toggle(kingdom.key("Hide Seen Animals", "Hide Seen Plants"), systemImage: "eye.slash", isOn: hideSeen)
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
                    Text(kingdom.key("Show \(resultCount) Animals", "Show \(resultCount) Plants"))
                        .font(.headline)
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .frame(maxWidth: 520)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        }
        .task {
            if showsTraitFilters { await catalog?.loadTraits() }
        }
        #if SCREENSHOTS
        .presentationDetents([.large])
        #else
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
    }
}
