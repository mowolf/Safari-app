import SwiftUI

/// Lets the user pick a country, a UN subregion (e.g. "Eastern Africa") or a continent.
struct RegionPickerView: View {
    @Binding var selection: String
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    /// Classic safari destinations, shown on top for quick access.
    private static let safariCountryCodes = ["KE", "TZ", "ZA", "BW", "NA", "ZM", "ZW", "UG", "RW", "IN", "LK", "EC"]

    var body: some View {
        NavigationStack {
            List {
                if searchText.isEmpty {
                    let favorites = Self.safariCountryCodes.compactMap { library.regionsByID["country:\($0)"] }
                    if !favorites.isEmpty {
                        Section("Popular Safari Destinations") {
                            ForEach(favorites) { row(for: $0) }
                        }
                    }
                    Section("Continents") {
                        ForEach(library.continents) { row(for: $0) }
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
            .navigationTitle("Choose Region")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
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

    private func row(for region: Region, title: String? = nil) -> some View {
        Button {
            selection = region.id
            dismiss()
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
                if region.id == selection {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
