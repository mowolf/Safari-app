import SwiftUI

/// A grid of selectable tiles directly on the background, without a card around it.
@MainActor
func finderTileSection<Item: Hashable, Tile: View, Footer: View>(
    _ title: LocalizedStringKey, columns: Int, items: [Item], @ViewBuilder tile: @escaping (Item) -> Tile,
    @ViewBuilder footer: () -> Footer = { EmptyView() }
) -> some View {
    let footer = footer()
    return Section {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
            ForEach(items, id: \.self) { item in tile(item) }
        }
        // A small inset keeps the outer tiles' corners inside the section's larger
        // rounded corners, which would otherwise clip them.
        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        .listRowBackground(Color.clear)
    } header: {
        Text(title)
    } footer: {
        footer
    }
}

/// The size slider used in Finder and list filters.
struct FinderSizeSection: View {
    let group: AnimalGroup?
    @Binding var size: SizeClass?

    var body: some View {
        let symbol = group?.symbol ?? "pawprint.fill"
        let tint = group?.color ?? .accentColor
        return Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(size?.title ?? String(localized: "Any Size"))
                            .font(.headline)
                            .contentTransition(.interpolate)
                        Text(sizeExample)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if size != nil {
                        Button("Any Size", systemImage: "xmark.circle.fill") {
                            withAnimation { size = nil }
                        }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.borderless)
                    }
                }
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.footnote)
                        .accessibilityHidden(true)
                    Slider(value: Binding(
                        get: { Double((size ?? .medium).rawValue) },
                        set: { value in
                            size = SizeClass(rawValue: Int(value.rounded()))
                        }
                    ), in: 0...Double(SizeClass.allCases.count - 1), step: 1, onEditingChanged: { editing in
                        if editing && size == nil { size = .medium }
                    })
                    .tint(size == nil ? .gray : tint)
                    .accessibilityLabel(Text("Size"))
                    .accessibilityValue(Text(size?.title ?? String(localized: "Any Size")))
                    Image(systemName: symbol)
                        .font(.title)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(size == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
            }
            .padding(.vertical, 6)
        } header: {
            Text("Size")
        } footer: {
            if group == nil {
                Text("Sizes are relative to the animal group: a large bird is duck-sized, a large insect is a big beetle.")
            }
        }
    }

    private var sizeExample: String {
        guard let size, let example = size.example(for: group) else {
            return String(localized: "Move the slider to choose a size.")
        }
        if group == .insects {
            return String(localized: "Body length \(example) or wingspan \(size.insectWingspanExample)")
        }
        return example
    }
}

/// The colour swatch layout shared by Finder and list filters.
struct FinderColourSection<Swatch: View>: View {
    @ViewBuilder var swatch: (AnimalColor) -> Swatch

    var body: some View {
        Section("Colours") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 14) {
                ForEach(AnimalColor.allCases) { color in swatch(color) }
            }
            .padding(.vertical, 8)
        }
    }
}


/// A selected location with its map preview and removal action.
struct FinderLocationCard: View {
    let point: GeoPoint
    let title: String
    var detail: String? = nil
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SightingMapPreview(point: point)
                .frame(width: 72, height: 72)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Remove Location", systemImage: "xmark.circle.fill") {
                withAnimation { remove() }
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .foregroundStyle(.secondary)
            .buttonStyle(.borderless)
        }
    }
}
