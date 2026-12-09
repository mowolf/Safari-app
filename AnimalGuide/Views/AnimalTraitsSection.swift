import SwiftUI

/// Size, sex differences, looks, habitat and habits of an animal, as a compact grid of
/// facts right below its name, readable at a glance.
struct AnimalTraitsSection: View {
    let animal: Animal
    let traits: AnimalTraits

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if traits.redListStatus != nil || traits.danger != nil {
                HStack(alignment: .top, spacing: 12) {
                    if let status = traits.redListStatus {
                        fact("IUCN Red List", systemImage: "leaf") {
                            RedListBadge(status: status)
                        }
                    }
                    if let danger = traits.danger {
                        fact("Caution", systemImage: "exclamationmark.triangle") {
                            Text(danger.title).foregroundStyle(.orange)
                        }
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                GridItem(.flexible(), spacing: 12, alignment: .topLeading)],
                      alignment: .leading, spacing: 12) {
                if let size = sizeText {
                    fact("Size", systemImage: "ruler") {
                        Text(size)
                        if let example = sizeExample {
                            Text(example).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !traits.colors.isEmpty {
                    fact(traits.hasMaleOnlyColors ? "Male Colours" : "Colours", systemImage: "paintpalette") {
                        colourPalette(traits.colors)
                    }
                }
                if !traits.patterns.isEmpty {
                    fact("Pattern", systemImage: "circle.grid.3x3") {
                        Text(traits.patterns.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if !sexTexts.isEmpty {
                    fact("Males and Females", systemImage: "circle.and.line.horizontal") {
                        Text(sexTexts.joined(separator: "\n"))
                    }
                }
                if !traits.habitats.isEmpty || traits.openness != nil
                    || traits.habitatMoisture != nil || traits.habitatLight != nil {
                    fact("Habitat", systemImage: "mountain.2") {
                        if !traits.habitats.isEmpty {
                            Text(traits.habitats.map(\.title).formatted(.list(type: .and)))
                        }
                        if let openness = traits.openness {
                            Text(openness.title).foregroundStyle(.secondary)
                        }
                        if let moisture = traits.habitatMoisture {
                            Text(moisture.title).foregroundStyle(.secondary)
                        }
                        if let light = traits.habitatLight {
                            Text(light.title).foregroundStyle(.secondary)
                        }
                    }
                }
                if !traits.lifestyle.isEmpty {
                    fact("Lives", systemImage: "location") {
                        Text(traits.lifestyle.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if !traits.activity.isEmpty {
                    fact("Active", systemImage: "clock") {
                        Text(traits.activity.map(\.title).formatted(.list(type: .or)))
                    }
                }
                if !traits.diet.isEmpty {
                    fact("Eats", systemImage: "fork.knife") {
                        Text(traits.diet.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if let migration = traits.migration {
                    fact("Migration", systemImage: "arrow.triangle.swap") { Text(migration.title) }
                }
                if let nest = traits.nest {
                    fact("Nest", systemImage: "bird") { Text(nest.lines.joined(separator: "\n")) }
                }
                if let elevation = traits.elevationRange {
                    fact("Elevation", systemImage: "mountain.2.fill") { Text(Self.formatDepth(elevation)) }
                }
                if traits.hibernates == true {
                    fact("Winter", systemImage: "snowflake") { Text("Hibernates or goes into torpor") }
                }
                if let depth = traits.depthRange {
                    fact("Depth", systemImage: "arrow.down.to.line") { Text(Self.formatDepth(depth)) }
                }
                if let group = groupText {
                    fact("Social Life", systemImage: "person.3") { Text(group) }
                }
                if let care = traits.parentalCare {
                    fact("Raising Young", systemImage: "figure.2.and.child.holdinghands") { Text(care.title) }
                }
                if traits.lifeCycle != nil || traits.developmentDays != nil {
                    fact("Life Cycle", systemImage: "arrow.triangle.2.circlepath") {
                        if let cycle = traits.lifeCycle { Text(cycle.title) }
                        if let days = traits.developmentDays {
                            Text(String(localized: "Egg to adult in about \(Self.formatDuration(days: days))"))
                        }
                    }
                }
                if !traits.larvalDiet.isEmpty {
                    fact("Young Eat", systemImage: "leaf.arrow.triangle.circlepath") {
                        Text(traits.larvalDiet.map(\.title).formatted(.list(type: .and)))
                    }
                }
                if let area = traits.homeRangeSquareKilometers {
                    fact("Home Range", systemImage: "map") {
                        Text(String(localized: "About \(Self.formatArea(area))"))
                    }
                }
                if !youngTexts.isEmpty {
                    fact(youngTitle, systemImage: traits.birth == .live ? "figure.and.child.holdinghands" : "oval.portrait") {
                        Text(youngTexts.joined(separator: "\n"))
                    }
                }
                if let days = traits.gestationDays {
                    fact("Pregnancy", systemImage: "calendar") { Text(Self.formatDuration(days: days)) }
                }
                if let days = traits.incubationDays {
                    fact("Incubation", systemImage: "calendar") { Text(Self.formatDuration(days: days)) }
                }
                if let days = traits.weaningDays {
                    fact("Weaning", systemImage: "drop") { Text(Self.formatDuration(days: days)) }
                }
                if let days = traits.maturityDays {
                    fact("Sexual Maturity", systemImage: "chart.line.uptrend.xyaxis") {
                        Text(Self.formatDuration(days: days))
                    }
                }
                if traits.lifespanYears != nil || traits.typicalLifespanYears != nil || traits.adultLifespanDays != nil {
                    fact("Lifespan", systemImage: "hourglass") {
                        if let years = traits.lifespanYears {
                            Text(String(localized: "Up to \(Self.formatDuration(days: years * 365.25))"))
                        }
                        if let years = traits.typicalLifespanYears {
                            Text(String(localized: "Usually \(Self.formatDuration(days: years * 365.25))"))
                        }
                        if let days = traits.adultLifespanDays {
                            Text(String(localized: "Adults live about \(Self.formatDuration(days: days))"))
                        }
                    }
                }
            }
            if !traits.plumageVariants.isEmpty {
                fact("Plumage Variants", systemImage: "bird") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(traits.plumageVariants, id: \.self) { variant in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(variant.title).fontWeight(.semibold)
                                colourPalette(variant.colors)
                            }
                        }
                    }
                    Text("Colours estimated from published illustrations.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !traits.biomes.isEmpty {
                fact("Biomes in Its Range", systemImage: "globe.europe.africa") {
                    BiomeBar(shares: traits.biomes)
                        .padding(.top, 2)
                }
            }
            if !traits.notes.isEmpty {
                fact("Did You Know?", systemImage: "lightbulb") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(traits.notes, id: \.self) { note in
                            Label {
                                Text(note.text)
                            } icon: {
                                Image(systemName: note.kind.symbol)
                                    .foregroundStyle(.secondary)
                            }
                            .labelStyle(NoteLabelStyle())
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private func colourPalette(_ colors: [AnimalColor]) -> some View {
        HStack(spacing: 3) {
            ForEach(colors, id: \.self) { color in
                Circle()
                    .fill(color.swatch)
                    .overlay(Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5))
                    .frame(width: 12, height: 12)
            }
        }
        .padding(.vertical, 2)
        .accessibilityHidden(true)
        Text(colors.map(\.title).formatted(.list(type: .and)))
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

    // MARK: Text

    private var sizeExample: String? {
        if traits.wingspanForSize(in: animal.group) != nil { return nil }
        return traits.sizeClass(for: animal.group)?.example(for: animal.group)
    }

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
            parts.insert(size.title, at: 0)
        }
        return parts.joined(separator: "\n")
    }

    private var sexTexts: [String] {
        var texts: [String] = []
        if let sexLooks = traits.sexLooks { texts.append(sexLooks.title) }
        if let sexSize = traits.sexSize { texts.append(sexSize.title) }
        return texts
    }

    /// "Mostly alone", "In colonies" or "Groups of about 20".
    private var groupText: String? {
        if let size = traits.groupSize, traits.socialSystem != .solitary {
            if size < 1.5 { return String(localized: "Mostly alone") }
            return String(localized: "Groups of about \(Self.formatCount(size))")
        }
        return traits.socialSystem?.title
    }

    private var youngTitle: LocalizedStringKey {
        switch traits.birth {
        case .live: "Young"
        case .eggs, .larvae: "Eggs"
        case nil: "Offspring"
        }
    }

    /// Eggs or young per clutch or litter, and how often.
    private var youngTexts: [String] {
        var texts: [String] = []
        if let birth = traits.birth { texts.append(birth.title) }
        if let young = traits.young {
            let count = Self.formatCount(young)
            switch traits.birth {
            case .live: texts.append(String(localized: "About \(count) per litter"))
            case .eggs, .larvae: texts.append(String(localized: "About \(count) per clutch"))
            case nil: texts.append(String(localized: "About \(count) per litter or clutch"))
            }
        }
        if let broods = traits.broodsPerYear {
            switch broods {
            case ..<0.85: texts.append(String(localized: "Every \(Self.formatDuration(days: 365.25 / broods))"))
            case ..<1.5: texts.append(String(localized: "Once a year"))
            default: texts.append(String(localized: "\(Self.formatCount(broods)) times a year"))
            }
        }
        return texts
    }

    /// Where the characteristics come from, for the end of the page.
    static func sourceNote(for traits: AnimalTraits) -> String {
        var seen = Set<String>()
        var sources = traits.sources
        if !traits.plumageVariants.isEmpty { sources.append("Han et al. 2026") }
        let names = sources.map { Self.sourceNames[$0] ?? $0 }.filter { seen.insert($0).inserted }
        var note = String(localized: "Sources: \(names.formatted(.list(type: .and))).")
        if traits.sources.contains("Wikipedia facts") {
            note += " " + String(localized: "Some facts and notes were read from the English Wikipedia article by an AI model and can contain mistakes.")
        } else if traits.sources.contains("Wikipedia") {
            note += " " + String(localized: "Colours, patterns and some sizes are read from the Wikipedia description and can be incomplete.")
        }
        return note
    }

    private static let sourceNames = [
        "RESOLVE": "RESOLVE Ecoregions 2017",
        "Amniote": "Amniote Life History Database",
        "Dale plumage": "Dale et al. 2015",
        "Meiri lizards": "Meiri 2018",
        "IUCN via Wikidata": "IUCN Red List (via Wikidata)",
        "AnAge": "AnAge (HAGR)",
        "SquamBase": "SquamBase 1.0",
        "Co-BreeD": "Co-BreeD",
        "Wikipedia facts": "Wikipedia",
        "Bird nests": "Chia et al. 2023 (bird nests)",
        "OdonTraits Europe (male colours)": "OdonTraits Europe",
    ]

    /// Whole numbers below 10 ("3"), two significant digits above ("7,700").
    static func formatCount(_ value: Double) -> String {
        if value < 9.5 { return max(1, Int(value.rounded())).formatted() }
        return value.formatted(.number.precision(.significantDigits(1...2)))
    }

    /// "16 days", "5 months" or "30 years".
    static func formatDuration(days: Double) -> String {
        switch days {
        case ..<60:
            let count = max(1, Int(days.rounded()))
            return String(localized: "\(count) days")
        case ..<730:
            let count = max(2, Int((days / 30.44).rounded()))
            return String(localized: "\(count) months")
        default:
            let count = Int((days / 365.25).rounded())
            return String(localized: "\(count) years")
        }
    }

    static func formatArea(_ squareKilometers: Double) -> String {
        let measurement: Measurement<UnitArea> = squareKilometers < 1
            ? Measurement(value: squareKilometers * 100, unit: .hectares)
            : Measurement(value: squareKilometers, unit: .squareKilometers)
        return measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                  numberFormatStyle: .number.precision(.significantDigits(1...2))))
    }

    /// "2–55 m" (depth or elevation)
    static func formatDepth(_ range: ClosedRange<Double>) -> String {
        let deepest = Measurement(value: range.upperBound, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.significantDigits(1...3))))
        return "\(range.lowerBound.formatted(.number.precision(.significantDigits(1...3))))–\(deepest)"
    }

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
        VStack(alignment: .leading, spacing: 6) {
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

            FlowLayout(spacing: 10) {
                ForEach(shown, id: \.biome) { share in
                    HStack(spacing: 4) {
                        Circle().fill(share.biome.color).frame(width: 8, height: 8)
                        Text(share.biome.title)
                        if share.biome.isMeasured {
                            Text(share.percent, format: .percent)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The IUCN Red List category as a coloured capsule with its code ("EN Endangered").
struct RedListBadge: View {
    let status: RedListStatus

    var body: some View {
        HStack(spacing: 6) {
            Text(status.rawValue)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(status == .vulnerable || status == .nearThreatened ? Color.black : Color.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(status.color, in: .rect(cornerRadius: 4))
                .accessibilityHidden(true)
            Text(status.title)
                .fontWeight(status.isThreatened ? .semibold : nil)
        }
    }
}

/// A note with a small icon aligned to its first line.
private struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon
                .font(.caption)
                .frame(width: 14)
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
