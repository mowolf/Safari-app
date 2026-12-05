import SwiftUI

/// Native list sections with parent headings shown once, above their first family.
struct TaxonomyListSections<Item, Rows: View>: View {
    let sections: [TaxonomySection<Item>]
    var node: BrowseNode = .root
    @ViewBuilder var rows: ([Item]) -> Rows

    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
            Section {
                rows(section.items)
            } header: {
                TaxonomySectionHeading(
                    current: section.taxonomy,
                    previous: index == 0 ? nil : sections[index - 1].taxonomy,
                    node: node
                )
            }
        }
    }
}

private struct TaxonomySectionHeading: View {
    let current: AnimalTaxonomy
    let previous: AnimalTaxonomy?
    let node: BrowseNode

    @Environment(AnimalLibrary.self) private var library

    var body: some View {
        let groupChanged = current.group != previous?.group
        let classChanged = groupChanged || current.className != previous?.className
        let orderChanged = classChanged || current.order != previous?.order
        let excluded = Set(node.constraints.map(\.rank))
        let showClass = current.className != current.group.rawValue && !excluded.contains(.className)
        let classIndent: CGFloat = node.group == nil ? 12 : 0
        let orderIndent = classIndent + (showClass && current.className != nil ? 12 : 0)
        let familyIndent = orderIndent + (!excluded.contains(.order) && current.order != nil ? 12 : 0)

        VStack(alignment: .leading, spacing: 4) {
            if groupChanged && node.group == nil {
                Text(current.group.title).font(.title2.bold()).foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            if classChanged, showClass, let name = current.className {
                rankHeading(.className, name, indent: classIndent, font: .headline)
            }
            if orderChanged, !excluded.contains(.order), let name = current.order {
                rankHeading(.order, name, indent: orderIndent, font: .headline)
            }
            if !excluded.contains(.family), let name = current.family {
                rankHeading(.family, name, indent: familyIndent, font: .subheadline.weight(.medium))
            }
        }
        .textCase(nil)
    }

    private func rankHeading(_ rank: TaxonRank, _ name: String, indent: CGFloat, font: Font) -> some View {
        Text(library.higherTaxon(rank, name)?.displayName ?? name)
            .font(font)
            .padding(.leading, indent)
            .accessibilityAddTraits(.isHeader)
    }
}
