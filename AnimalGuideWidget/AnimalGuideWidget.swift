import SwiftUI
import WidgetKit

@main
struct AnimalGuideWidgetBundle: WidgetBundle {
    var body: some Widget {
        LifeListProgressWidget()
    }
}

/// Progress on the life list in the selected region, plus the latest animals seen.
struct LifeListProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.widgetKind, provider: SnapshotProvider()) { entry in
            ProgressWidgetView(entry: entry)
        }
        .configurationDisplayName("Life List Progress")
        .description("How many animals of your region you have seen, and the latest ones.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// The app writes a new snapshot and reloads the timeline after every change,
/// so a single entry that never expires is enough.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = WidgetStore.load() ?? (context.isPreview ? .placeholder : WidgetSnapshot())
        completion(SnapshotEntry(date: .now, snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = SnapshotEntry(date: .now, snapshot: WidgetStore.load() ?? WidgetSnapshot())
        completion(Timeline(entries: [entry], policy: .never))
    }
}

struct ProgressWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var snapshot: WidgetSnapshot { entry.snapshot }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .containerBackground(for: .widget) {
            Color(.systemBackground)
        }
    }

    // MARK: Home screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Spacer(minLength: 0)
            if snapshot.regionName != nil {
                Text(snapshot.seenInRegion, format: .number)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text("of \(snapshot.totalInRegion) seen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: snapshot.regionFraction)
                    .tint(.green)
            } else {
                Text(snapshot.lifeListCount, format: .number)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                (snapshot.lifeListCount == 1 ? Text("animal seen") : Text("animals seen"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 14) {
            small
            if snapshot.recent.isEmpty {
                Text("Animals you mark as seen appear here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 8) {
                    ForEach(snapshot.recent, id: \.self) { animal in
                        RecentAnimalTile(animal: animal)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "binoculars.fill")
                .foregroundStyle(.green)
            Text(snapshot.regionName ?? String(localized: "Life List"))
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
    }

    // MARK: Lock screen

    private var circular: some View {
        Gauge(value: snapshot.regionName == nil ? 0 : snapshot.regionFraction) {
            Image(systemName: "binoculars.fill")
        } currentValueLabel: {
            Text(snapshot.regionName == nil ? snapshot.lifeListCount : snapshot.seenInRegion, format: .number)
                .minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
                .widgetAccentable()
            if snapshot.regionName != nil {
                Text("\(snapshot.seenInRegion) of \(snapshot.totalInRegion) seen")
                    .font(.headline)
                Gauge(value: snapshot.regionFraction) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
            } else {
                (snapshot.lifeListCount == 1 ? Text("\(snapshot.lifeListCount) animal seen")
                                             : Text("\(snapshot.lifeListCount) animals seen"))
                    .font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Photo (or group symbol) and name of a recently seen animal.
private struct RecentAnimalTile: View {
    let animal: WidgetSnapshot.RecentAnimal

    var body: some View {
        VStack(spacing: 4) {
            Color.green.opacity(0.15)
                .overlay {
                    if let url = WidgetStore.photoURL(taxonID: animal.taxonID),
                       let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: animal.symbol)
                            .font(.title2)
                            .foregroundStyle(.green)
                    }
                }
                .clipShape(.rect(cornerRadius: 10))
                .aspectRatio(1, contentMode: .fit)
            Text(animal.name)
                .font(.caption2)
                .lineLimit(1)
        }
    }
}
