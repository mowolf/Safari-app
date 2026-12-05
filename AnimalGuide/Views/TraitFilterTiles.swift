import SwiftUI

/// Finder's tiles, reused for exact trait filters in the browse and life lists.
struct TraitFilterTiles: View {
    @Binding var selection: BrowseTraitFilters
    var count: ((BrowseTraitFilters) -> Int)? = nil

    var body: some View {
        tiles("Size", values: SizeClass.allCases, key: \.size, title: { $0.title }, symbol: { _ in "ruler" })
        Section("Colours") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 14) {
                ForEach(AnimalColor.allCases) { color in
                    ColorSwatchButton(color: color, isSelected: selection.colour == color,
                                      effect: effect(for: color, at: \.colour)) {
                        selection.colour = selection.colour == color ? nil : color
                    }
                }
            }
            .padding(.vertical, 8)
            .filterTileRow()
        }
        tiles("Pattern", values: AnimalPattern.allCases, key: \.pattern, title: { $0.title }, symbol: { $0.symbol })
        tiles("Habitat", values: HabitatFilter.allCases, key: \.habitat, title: { $0.title }, symbol: { $0.symbol })
        tiles("Biome", values: Biome.allCases, key: \.biome, title: { $0.title }, symbol: { _ in "globe" })
        tiles("Where It Lives", values: Lifestyle.allCases, key: \.lifestyle, title: { $0.title }, symbol: { $0.symbol })
        tiles("Time of Day", values: Activity.allCases, key: \.activity, title: { $0.title }, symbol: { $0.symbol })
    }

    private func effect<Value: Equatable>(for value: Value,
                                         at key: WritableKeyPath<BrowseTraitFilters, Value?>) -> FinderPreview.Effect? {
        guard let count, selection[keyPath: key] != value else { return nil }
        var candidate = selection
        candidate[keyPath: key] = value
        return FinderPreview.Effect(confirmed: count(candidate), isUseless: false)
    }

    private func tiles<Value: Hashable>(
        _ heading: LocalizedStringKey, values: [Value], key: WritableKeyPath<BrowseTraitFilters, Value?>,
        title: @escaping (Value) -> String, symbol: @escaping (Value) -> String
    ) -> some View {
        Section(heading) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 10)], spacing: 10) {
                ForEach(values, id: \.self) { value in
                    FinderTile(title: title(value), symbol: symbol(value), isSelected: selection[keyPath: key] == value,
                               effect: effect(for: value, at: key)) {
                        selection[keyPath: key] = selection[keyPath: key] == value ? nil : value
                    }
                }
            }
            .filterTileRow()
        }
    }
}

extension View {
    func filterTileRow() -> some View {
        listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
