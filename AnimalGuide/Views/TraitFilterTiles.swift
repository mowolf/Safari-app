import SwiftUI

/// Finder's controls, reused for exact trait filters in the browse and life lists.
struct TraitFilterTiles: View {
    @Binding var selection: BrowseTraitFilters
    var group: AnimalGroup? = nil

    var body: some View {
        FinderSizeSection(group: group, size: $selection.size)
        FinderColourSection { color in
            ColorSwatchButton(color: color, isSelected: selection.colour == color, showsMatchCount: false) {
                selection.colour = selection.colour == color ? nil : color
            }
        }
        tiles("Pattern", values: AnimalPattern.allCases, key: \.pattern, title: { $0.title }, symbol: { $0.symbol })
        tiles("Habitat", values: HabitatFilter.allCases, key: \.habitat, title: { $0.title }, symbol: { $0.symbol })
        tiles("Biome", values: Biome.allCases, key: \.biome, title: { $0.title }, symbol: { _ in "globe" })
        tiles("Where It Lives", values: Lifestyle.allCases, key: \.lifestyle, title: { $0.title }, symbol: { $0.symbol })
        tiles("Time of Day", values: Activity.allCases, key: \.activity, columns: 3, style: .large,
              title: { $0.title }, symbol: { $0.symbol })
    }

    private func tiles<Value: Hashable>(
        _ heading: LocalizedStringKey, values: [Value], key: WritableKeyPath<BrowseTraitFilters, Value?>,
        columns: Int = 2, style: FinderTile.Style = .compact,
        title: @escaping (Value) -> String, symbol: @escaping (Value) -> String
    ) -> some View {
        finderTileSection(heading, columns: columns, items: values) { value in
            FinderTile(title: title(value), symbol: symbol(value), style: style,
                       isSelected: selection[keyPath: key] == value) {
                selection[keyPath: key] = selection[keyPath: key] == value ? nil : value
            }
        }
    }
}
