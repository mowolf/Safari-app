import SwiftUI

/// Size, sex differences, looks, habitat and habits of an animal on its detail page.
struct AnimalTraitsSection: View {
    let animal: Animal
    let traits: AnimalTraits

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Characteristics").font(.title2.bold())
            VStack(alignment: .leading, spacing: 14) {
                if let size = sizeText {
                    row("Size", systemImage: "ruler") { Text(size) }
                }
                if !sexTexts.isEmpty {
                    row("Males and Females", systemImage: "circle.and.line.horizontal") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(sexTexts, id: \.self) { Text($0) }
                        }
                    }
                }
                if !traits.colors.isEmpty {
                    row("Colours", systemImage: "paintpalette") {
                        FlowLayout(spacing: 6) {
                            ForEach(traits.colors, id: \.self) { color in
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(color.swatch)
                                        .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                                        .frame(width: 12, height: 12)
                                    Text(color.title)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.fill.tertiary, in: .capsule)
                            }
                        }
                    }
                }
                if !traits.patterns.isEmpty {
                    row("Pattern", systemImage: "circle.grid.3x3") {
                        Text(traits.patterns.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if !traits.habitats.isEmpty {
                    row("Habitat", systemImage: "mountain.2") {
                        Text(traits.habitats.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if !traits.lifestyle.isEmpty {
                    row("Lives", systemImage: "location") {
                        Text(traits.lifestyle.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if !traits.activity.isEmpty {
                    row("Active", systemImage: "clock") {
                        Text(traits.activity.map(\.title).formatted(.list(type: .or)))
                    }
                }
                if !traits.diet.isEmpty {
                    row("Eats", systemImage: "fork.knife") {
                        Text(traits.diet.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if let migration = traits.migration {
                    row("Migration", systemImage: "arrow.triangle.swap") { Text(migration.title) }
                }
                if !traits.biomes.isEmpty {
                    row("Biomes in Its Range", systemImage: "globe.europe.africa") {
                        BiomeBar(shares: traits.biomes)
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: .rect(cornerRadius: 16))

            Text(sourceNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func row<Content: View>(_ title: LocalizedStringKey, systemImage: String,
                                    @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(animal.group.color)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Text

    private var sizeText: String? {
        var parts: [String] = []
        if let length = traits.lengthCentimeters {
            let kind = traits.lengthKind ?? .total
            parts.append("\(kind.title) \(Self.formatLength(length))")
        }
        if let wingspan = traits.wingspanCentimeters {
            parts.append(String(localized: "Wingspan \(Self.formatLength(wingspan))"))
        }
        if let mass = traits.massGrams {
            parts.append(String(localized: "Weight \(Self.formatMass(mass))"))
        }
        guard !parts.isEmpty else { return nil }
        if let size = traits.sizeClass(for: animal.group) {
            let comparison = size.example(for: animal.group).map { " (\($0))" } ?? ""
            parts.insert(size.title + comparison, at: 0)
        }
        return parts.joined(separator: "\n")
    }

    private var sexTexts: [String] {
        var texts: [String] = []
        if let sexLooks = traits.sexLooks { texts.append(sexLooks.title) }
        if let sexSize = traits.sexSize { texts.append(sexSize.title) }
        return texts
    }

    private var sourceNote: String {
        let names = traits.sources.map { Self.sourceNames[$0] ?? $0 }
        var note = String(localized: "Sources: \(names.formatted(.list(type: .and))).")
        if traits.sources.contains("Wikipedia") {
            note += " " + String(localized: "Colours, patterns and some sizes are read from the Wikipedia description and can be incomplete.")
        }
        return note
    }

    private static let sourceNames = [
        "RESOLVE": "RESOLVE Ecoregions 2017",
        "Amniote": "Amniote Life History Database",
        "Dale plumage": "Dale et al. 2015",
        "Meiri lizards": "Meiri 2018",
    ]

    static func formatLength(_ centimeters: Double) -> String {
        let measurement: Measurement<UnitLength> = switch centimeters {
        case ..<1: Measurement(value: centimeters * 10, unit: .millimeters)
        case ..<100: Measurement(value: centimeters, unit: .centimeters)
        default: Measurement(value: centimeters / 100, unit: .meters)
        }
        return measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                  numberFormatStyle: .number.precision(.significantDigits(1...3))))
    }

    static func formatMass(_ grams: Double) -> String {
        let measurement: Measurement<UnitMass> = switch grams {
        case ..<1000: Measurement(value: grams, unit: .grams)
        case ..<1_000_000: Measurement(value: grams / 1000, unit: .kilograms)
        default: Measurement(value: grams / 1_000_000, unit: .metricTons)
        }
        return measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                  numberFormatStyle: .number.precision(.significantDigits(1...3))))
    }
}

/// Stacked bar of the biomes in a range with a legend.
private struct BiomeBar: View {
    let shares: [BiomeShare]

    private var shown: [BiomeShare] { Array(shares.prefix(5)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let total = max(1, shown.map(\.percent).reduce(0, +))
                HStack(spacing: 2) {
                    ForEach(shown, id: \.biome) { share in
                        Rectangle()
                            .fill(share.biome.color)
                            .frame(width: max(2, (proxy.size.width - CGFloat(shown.count - 1) * 2)
                                              * CGFloat(share.percent) / CGFloat(total)))
                    }
                }
                .clipShape(.capsule)
            }
            .frame(height: 10)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                ForEach(shown, id: \.biome) { share in
                    HStack(spacing: 6) {
                        Circle().fill(share.biome.color).frame(width: 8, height: 8)
                        Text(share.biome.title)
                        Spacer()
                        Text(share.percent, format: .percent)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
