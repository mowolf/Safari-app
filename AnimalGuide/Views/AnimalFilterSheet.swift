import SwiftUI

/// Every filter of a species list in one sheet: group, habitat, where the animals live
/// and what to show. Changes apply at once; the bottom button shows the resulting count.
struct AnimalFilterSheet: View {
    /// Offer the group chips (lists that mix groups).
    let showsGroups: Bool
    let groupCounts: [AnimalGroup: Int]
    let habitatCounts: [HabitatFilter: Int]
    let resultCount: Int
    @Binding var hideSeen: Bool
    @Binding var onlyNamed: Bool
    let isFiltering: Bool
    let clearAll: () -> Void

    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss
    @State private var isPickingLocation = false

    var body: some View {
        @Bindable var catalog = catalog
        NavigationStack {
            Form {
                if showsGroups {
                    Section("Animal Group") {
                        FlowLayout(spacing: 8) {
                            ForEach(AnimalGroup.allCases.filter { groupCounts[$0, default: 0] > 0 || catalog.listGroupFilter == $0 }) { group in
                                FilterChip(title: group.title, symbol: group.symbol, count: groupCounts[group, default: 0],
                                           color: group.color, isSelected: catalog.listGroupFilter == group) {
                                    catalog.listGroupFilter = catalog.listGroupFilter == group ? nil : group
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section("Habitat") {
                    if catalog.traitsLoaded {
                        FlowLayout(spacing: 8) {
                            ForEach(HabitatFilter.allCases.filter { habitatCounts[$0, default: 0] > 0 || catalog.habitatFilter == $0 }) { habitat in
                                FilterChip(title: habitat.title, symbol: habitat.symbol, count: habitatCounts[habitat, default: 0],
                                           color: .teal, isSelected: catalog.habitatFilter == habitat) {
                                    catalog.habitatFilter = catalog.habitatFilter == habitat ? nil : habitat
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                }

                Section("Where") {
                    Toggle(isOn: $catalog.endemicOnly) {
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

                Section("Show") {
                    Toggle("Hide Seen Animals", systemImage: "eye.slash", isOn: $hideSeen)
                    Toggle("Only With Common Names", systemImage: "character.bubble", isOn: $onlyNamed)
                }
            }
            .animation(.snappy, value: catalog.listGroupFilter)
            .animation(.snappy, value: catalog.habitatFilter)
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
