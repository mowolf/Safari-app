import SwiftUI

/// Lets the user pick one or more countries, UN subregions (e.g. "Eastern Africa"),
/// continents or the whole world. Tapping a row toggles it; the selection is applied with the Done button pinned to the bottom.
struct RegionPickerView: View {
    @Binding var selection: [String]
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [String] = []
    @State private var searchText = ""

    /// Classic safari destinations, shown on top for quick access.
    private static let safariCountryCodes = ["KE", "TZ", "ZA", "BW", "NA", "ZM", "ZW", "UG", "RW", "IN", "LK", "EC"]

    var body: some View {
        NavigationStack {
            List {
                if searchText.isEmpty, let world = library.regionsByID[Region.worldID] {
                    Section {
                        row(for: world)
                    }
                }
                if !draft.isEmpty && searchText.isEmpty {
                    Section {
                        selectedChips
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } header: {
                        Text("Selected")
                    }
                }
                if searchText.isEmpty {
                    Section("Continents") {
                        ForEach(library.continents) { row(for: $0) }
                    }
                    let favorites = Self.safariCountryCodes.compactMap { library.regionsByID["country:\($0)"] }
                    if !favorites.isEmpty {
                        Section("Popular Safari Destinations") {
                            ForEach(favorites) { row(for: $0) }
                        }
                    }
                    ForEach(library.continents) { continent in
                        ForEach(library.subregions(of: continent)) { subregion in
                            Section(subregion.displayName) {
                                row(for: subregion, title: String(localized: "All of \(subregion.displayName)"))
                                ForEach(library.countries(in: subregion)) { row(for: $0) }
                            }
                        }
                    }
                } else {
                    ForEach(searchResults) { row(for: $0) }
                }
            }
            .overlay {
                if !searchText.isEmpty && searchResults.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Country or region")
            .navigationTitle("Choose Regions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            // A persistent bottom button rather than a toolbar item: the navigation bar's
            // items hide while the search field is active, and this inset stays above the keyboard.
            .safeAreaInset(edge: .bottom) {
                Button {
                    selection = draft
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .frame(maxWidth: 520)
                .disabled(draft.isEmpty)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .onAppear { draft = selection }
        }
    }

    private var searchResults: [Region] {
        library.regions
            .filter {
                $0.displayName.localizedStandardContains(searchText)
                    || $0.name.localizedStandardContains(searchText)
                    || ($0.isoCode?.caseInsensitiveCompare(searchText) == .orderedSame)
            }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private func toggle(_ region: Region) {
        if let index = draft.firstIndex(of: region.id) {
            draft.remove(at: index)
        } else {
            draft.append(region.id)
        }
    }

    /// Removable chips for the current selection.
    private var selectedChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draft.compactMap { library.regionsByID[$0] }) { region in
                    Button {
                        withAnimation(.snappy) { toggle(region) }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(region.flag ?? "") \(region.displayName)")
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.fill.tertiary, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Remove \(region.displayName)"))
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func row(for region: Region, title: String? = nil) -> some View {
        let isSelected = draft.contains(region.id)
        return Button {
            withAnimation(.snappy) { toggle(region) }
        } label: {
            HStack(spacing: 12) {
                Group {
                    if let flag = region.flag {
                        Text(flag)
                    } else {
                        Image(systemName: region.symbol)
                            .foregroundStyle(.tint)
                    }
                }
                .font(.title2)
                .frame(width: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title ?? region.displayName)
                        .foregroundStyle(.primary)
                    Text("\(region.taxonCount) species")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
