import SwiftUI

/// The feature choices shared by the finder and the list filters, in the same order and
/// with the same options: size, colours, pattern, habitat, way of life and time of day.
/// Every kind except size takes several choices.
struct TraitFilterSections: View {
    let group: AnimalGroup?
    @Binding var size: SizeClass?
    @Binding var colors: Set<AnimalColor>
    @Binding var patterns: Set<AnimalPattern>
    @Binding var landscapes: Set<Landscape>
    @Binding var lifestyles: Set<Lifestyle>
    @Binding var activities: Set<Activity>
    /// The finder's preview of what each choice would do; nil in the list filters.
    var effect: ((FinderOption) -> FinderPreview.Effect?)? = nil

    var body: some View {
        FinderSizeSection(group: group, size: $size)

        FinderColourSection { color in
            ColorSwatchButton(color: color, isSelected: colors.contains(color),
                              effect: effect?(.color(color)), showsMatchCount: effect != nil) {
                colors.formSymmetricDifference([color])
            }
        }

        tiles("Pattern", values: AnimalPattern.allCases, selection: $patterns, option: FinderOption.pattern,
              title: \.title, symbol: \.symbol)
        tiles("Habitat", values: Landscape.allCases, selection: $landscapes, option: FinderOption.landscape,
              title: \.title, symbol: \.symbol)
        tiles("Way of Life", values: Lifestyle.filterOptions, selection: $lifestyles, option: FinderOption.lifestyle,
              title: \.title, symbol: \.symbol)
        tiles("Time of Day", values: Activity.allCases, selection: $activities, option: FinderOption.activity,
              columns: 3, style: .large, title: \.title, symbol: \.symbol)
    }

    private func tiles<Value: Hashable>(
        _ heading: LocalizedStringKey, values: [Value], selection: Binding<Set<Value>>,
        option: @escaping (Value) -> FinderOption, columns: Int = 2, style: FinderTile.Style = .compact,
        title: KeyPath<Value, String>, symbol: KeyPath<Value, String>
    ) -> some View {
        finderTileSection(heading, columns: columns, items: values) { value in
            FinderTile(title: value[keyPath: title], symbol: value[keyPath: symbol], style: style,
                       isSelected: selection.wrappedValue.contains(value), effect: effect?(option(value))) {
                selection.wrappedValue.formSymmetricDifference([value])
            }
        }
    }
}

extension TraitFilterSections {
    /// The list filters' choices.
    init(selection: Binding<BrowseTraitFilters>, group: AnimalGroup?) {
        self.init(group: group, size: selection.size, colors: selection.colors, patterns: selection.patterns,
                  landscapes: selection.landscapes, lifestyles: selection.lifestyles,
                  activities: selection.activities)
    }
}
