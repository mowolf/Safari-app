import SwiftUI

/// Where a plant is native, when it flowers and fruits, mushroom features and uses, as a
/// compact grid of facts below its name (the plant side's `AnimalTraitsSection`). Animals use
/// it for where they were introduced and the months they are seen.
struct PlantTraitsSection: View {
    let animal: Animal
    let traits: PlantTraits?
    /// Native or introduced, by region id (`AnimalDatabase.nativeStatuses(for:)`).
    let statuses: [String: NativeStatus]
    /// Months an animal is seen (`taxon_season`).
    var season: AnimalSeason? = nil

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?

    static func hasContent(traits: PlantTraits?, statuses: [String: NativeStatus], season: AnimalSeason? = nil) -> Bool {
        !(traits?.isEmpty ?? true) || !statuses.isEmpty || season != nil
    }

    private var isFungus: Bool { animal.group == .fungi || animal.group == .lichens }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !originLines.isEmpty {
                fact("Origin", systemImage: "leaf.arrow.triangle.circlepath") {
                    ForEach(originLines, id: \.text) { line in
                        Text(line.text)
                            .foregroundStyle(line.status.color)
                            .fontWeight(line.status == .invasive ? .semibold : nil)
                    }
                }
            }
            if let season {
                seasonFact("When to See", systemImage: "calendar", months: season.months, color: animal.group.color,
                            southern: season.southernHemisphere)
            }
            if let traits {
                if !traits.edibility.isEmpty {
                    edibility(traits.edibility)
                }
                if let toxicity = traits.toxicity, toxicity != .none {
                    fact("Toxicity", systemImage: "exclamationmark.triangle") {
                        Text(toxicity.title)
                            .foregroundStyle(toxicity.color)
                            .fontWeight(toxicity == .slight ? nil : .semibold)
                        Text("To people or livestock, from USDA PLANTS. Don't eat wild plants because of this app.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                    GridItem(.flexible(), spacing: 12, alignment: .topLeading)],
                          alignment: .leading, spacing: 12) {
                    if !traits.hymenium.isEmpty {
                        fact("Underside", systemImage: "circle.bottomhalf.filled") {
                            Text(traits.hymenium.map(\.title).formatted(.list(type: .or)))
                        }
                    }
                    if !traits.capShapes.isEmpty {
                        fact("Cap", systemImage: "umbrella") {
                            Text(traits.capShapes.map(\.title).formatted(.list(type: .or)))
                        }
                    }
                    if !traits.attachment.isEmpty {
                        fact("Gill Attachment", systemImage: "line.3.horizontal") {
                            Text(traits.attachment.map(\.title).formatted(.list(type: .or)))
                        }
                    }
                    if !traits.stipe.isEmpty {
                        fact("Stem", systemImage: "line.vertical") {
                            Text(traits.stipe.map(\.title).formatted(.list(type: .and)))
                        }
                    }
                    if !traits.sporePrint.isEmpty {
                        fact("Spore Print", systemImage: "circle.dotted") {
                            HStack(spacing: 3) {
                                ForEach(traits.sporePrint, id: \.self) { color in
                                    Circle()
                                        .fill(color.swatch)
                                        .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                                        .frame(width: 12, height: 12)
                                }
                            }
                            .padding(.vertical, 2)
                            .accessibilityHidden(true)
                            Text(traits.sporePrint.map(\.title).formatted(.list(type: .or)))
                        }
                    }
                    if !traits.ecology.isEmpty {
                        fact("Lives", systemImage: "tree") {
                            Text(traits.ecology.map(\.title).formatted(.list(type: .or)))
                        }
                    }
                    if let color = traits.flowerColor {
                        fact("Flower Color", systemImage: "camera.macro") { colorLine(color) }
                    }
                    if let color = traits.fruitColor {
                        fact("Fruit Color", systemImage: "laurel.leading") { colorLine(color) }
                    }
                    if let height = traits.heightMeters {
                        fact("Height", systemImage: "arrow.up.and.down") {
                            Text("Up to \(Measurement(value: height, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .general, numberFormatStyle: .number.precision(.significantDigits(1...2)))))")
                        }
                    }
                    if let evergreen = traits.evergreen {
                        fact("Leaves", systemImage: "leaf") {
                            Text(evergreen ? "Evergreen" : "Deciduous")
                        }
                    }
                    if !traits.uses.isEmpty {
                        fact("Used For", systemImage: "basket") {
                            Text(traits.uses.map(\.title).formatted(.list(type: .and)))
                        }
                    }
                }
                if let flowering = traits.flowering {
                    seasonFact("Flowers", systemImage: "camera.macro", months: flowering, color: .pink,
                           southern: traits.southernHemisphere)
                }
                if let fruiting = traits.fruiting {
                    seasonFact(isFungus ? LocalizedStringKey("Mushroom Season") : LocalizedStringKey("Fruits and Seeds"),
                           systemImage: isFungus ? "calendar" : "laurel.leading", months: fruiting,
                           color: isFungus ? .brown : .orange, southern: traits.southernHemisphere)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: .rect(cornerRadius: 16))
    }

    // MARK: Origin

    private struct OriginLine {
        let text: String
        let status: NativeStatus
    }

    /// "Native to Germany" for each selected region with a record; without one (the world,
    /// or regions without records) the continents where it is native and introduced.
    private var originLines: [OriginLine] {
        let selected = (catalog?.regions ?? []).filter { $0.id != Region.worldID }
        let regional: [OriginLine] = selected.compactMap { region in
            switch statuses[region.id] {
            case .native: OriginLine(text: String(localized: "Native to \(region.displayName)"), status: .native)
            case .introduced: OriginLine(text: String(localized: "Introduced in \(region.displayName)"), status: .introduced)
            case .invasive: OriginLine(text: String(localized: "Invasive in \(region.displayName)"), status: .invasive)
            case nil: nil
            }
        }
        if !regional.isEmpty { return regional }
        func continents(_ status: NativeStatus) -> [String] {
            statuses.filter { $0.key.hasPrefix("continent:") && $0.value == status }
                .compactMap { library.regionsByID[$0.key]?.displayName }
                .sorted()
        }
        var lines: [OriginLine] = []
        let native = continents(.native)
        let introduced = continents(.introduced)
        if !native.isEmpty {
            lines.append(OriginLine(text: String(localized: "Native to \(native.formatted(.list(type: .and)))"),
                                    status: .native))
        }
        if !introduced.isEmpty {
            lines.append(OriginLine(text: String(localized: "Introduced in \(introduced.formatted(.list(type: .and)))"),
                                    status: .introduced))
        }
        let invasive = continents(.invasive)
        if !invasive.isEmpty {
            lines.append(OriginLine(text: String(localized: "Invasive in \(invasive.formatted(.list(type: .and)))"),
                                    status: .invasive))
        }
        return lines
    }

    private func colorLine(_ color: PlantColor) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color.swatch)
                .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(color.title)
        }
    }

    // MARK: Edibility

    private func edibility(_ values: [Edibility]) -> some View {
        let dangerous = values.contains(where: \.isDangerous)
        return fact("Edibility", systemImage: dangerous ? "exclamationmark.triangle" : "fork.knife") {
            HStack(spacing: 0) {
                ForEach(Array(values.enumerated()), id: \.element) { index, value in
                    if index > 0 { Text(verbatim: ", ") }
                    Text(value.title)
                        .foregroundStyle(value.color)
                        .fontWeight(value.isDangerous ? .semibold : nil)
                }
            }
            Text("Never eat a wild mushroom because of this app. Many edible mushrooms have deadly look-alikes; only an expert who sees the mushroom can tell.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Seasons

    private func seasonFact(_ title: LocalizedStringKey, systemImage: String, months: [Int], color: Color,
                        southern: Bool) -> some View {
        fact(title, systemImage: systemImage) {
            if let text = PlantTraits.seasonText(months) {
                Text(text)
            }
            MonthStrip(values: months, color: color)
                .padding(.top, 2)
            Text(southern ? LocalizedStringKey("Southern Hemisphere, from iNaturalist observations")
                          : LocalizedStringKey("Northern Hemisphere, from iNaturalist observations"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func fact<Content: View>(_ title: LocalizedStringKey, systemImage: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(animal.group.color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) { content() }
                    .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Sources

    /// Where the plant facts come from, for the end of the page.
    static func sourceNote(traits: PlantTraits?, statuses: [String: NativeStatus], isPlant: Bool,
                           hasSeason: Bool = false) -> String? {
        var names: [String] = []
        if hasSeason { names.append("iNaturalist") }
        if isPlant && !statuses.isEmpty { names.append("WCVP (Royal Botanic Gardens, Kew)") }
        if statuses.values.contains(where: \.isIntroduced) && (!isPlant || statuses.values.contains(.invasive)) {
            names.append("GRIIS (IUCN Invasive Species Specialist Group)")
        }
        for source in traits?.sources ?? [] {
            if let name = sourceNames[source], !names.contains(name) { names.append(name) }
        }
        guard !names.isEmpty else { return nil }
        return isPlant ? String(localized: "Plant facts: \(names.formatted(.list(type: .and))).")
                       : String(localized: "Sources: \(names.formatted(.list(type: .and))).")
    }

    private static let sourceNames = [
        "inaturalist_phenology": "iNaturalist",
        "wikipedia_mycomorphbox": "Wikipedia",
        "wikidata_uses": "Wikidata",
        "usda_plants": "USDA PLANTS",
    ]
}

private extension NativeStatus {
    var color: Color {
        switch self {
        case .native: .primary
        case .introduced: .orange
        case .invasive: .red
        }
    }
}

/// Twelve bars, January first, each as high as the month's share of the peak.
private struct MonthStrip: View {
    let values: [Int]
    let color: Color

    var body: some View {
        let symbols = Calendar.current.veryShortStandaloneMonthSymbols
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<12, id: \.self) { month in
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color.opacity(values[month] >= 3 ? 1 : 0.45))
                        .frame(height: max(2, CGFloat(values[month]) / 9 * 22))
                        .frame(height: 22, alignment: .bottom)
                    Text(verbatim: symbols[month])
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: 260)
        .accessibilityHidden(true)
    }
}
