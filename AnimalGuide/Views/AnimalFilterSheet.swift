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

    var body: some View {
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort By", selection: $selection) {
                ForEach(Option.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }
}

// MARK: - Filter button

/// Toolbar button that opens the filter sheet; filled and orange while a filter is on.
struct FilterButton: View {
    let isFiltering: Bool
    let action: () -> Void

    var body: some View {
        Button("Filter", systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill"
                                                    : "line.3.horizontal.decrease", action: action)
            .tint(isFiltering ? .orange : nil)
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
        ActiveFilter(id: "habitat", title: habitat.title, symbol: habitat.symbol, color: .teal, remove: remove)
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
                                        color: .orange) { catalog.endemicOnly = false })
        }
        if let location = catalog.locationFilter {
            filters.append(ActiveFilter(id: "location", title: location.title, symbol: "mappin.and.ellipse",
                                        color: .red) { catalog.clearLocationFilter() })
        }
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
    /// Habitat chips (the catalog's habitat filter); needs the catalog's traits.
    var habitatCounts: [HabitatFilter: Int]?
    var tags: (tags: [AnimalTag], counts: [PersistentIdentifier: Int], selection: Binding<AnimalTag?>)?
    /// The catalog's endemic and location filters.
    var showsRegionFilters = false
    var hideSeen: Binding<Bool>?
    var onlyNamed: Binding<Bool>?
    let resultCount: Int
    let isFiltering: Bool
    let clearAll: () -> Void

    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @Environment(\.dismiss) private var dismiss
    @State private var isPickingLocation = false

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

                if let habitatCounts, let catalog {
                    Section("Habitat") {
                        if catalog.traitsLoaded {
                            FlowLayout(spacing: 8) {
                                ForEach(HabitatFilter.allCases.filter {
                                    habitatCounts[$0, default: 0] > 0 || catalog.habitatFilter == $0
                                }) { habitat in
                                    FilterChip(title: habitat.title, symbol: habitat.symbol,
                                               count: habitatCounts[habitat, default: 0], color: .teal,
                                               isSelected: catalog.habitatFilter == habitat) {
                                        withAnimation(.snappy) {
                                            catalog.habitatFilter = catalog.habitatFilter == habitat ? nil : habitat
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity)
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
                        Toggle(isOn: Bindable(catalog).endemicOnly) {
                            Label("Endemic to \(catalog.displayName)", systemImage: "star")
                            Text(catalog.endemicCount == 0
                                 ? String(localized: "No animals live only here")
                                 : String(localized: "\(catalog.endemicCount) animals live nowhere else"))
                        }
                        .disabled(catalog.endemicCount == 0 && !catalog.endemicOnly)
                        Menu {
                            LocationFilterMenuItems(isPickingOnMap: $isPickingLocation)
                        } label: {
                            LabeledContent {
                                if catalog.isUpdatingLocation {
                                    ProgressView()
                                } else {
                                    Text(catalog.locationFilter?.title ?? String(localized: "Anywhere"))
                                        .lineLimit(1)
                                }
                            } label: {
                                Label("Only Animals Living Here", systemImage: "mappin.and.ellipse")
                            }
                        }
                        .foregroundStyle(.primary)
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
            .locationFilterMapSheet(isPresented: $isPickingLocation)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
