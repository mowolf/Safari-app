import SwiftUI
import SwiftData
import WidgetKit

extension View {
    /// Keeps the home screen widget's data up to date and merges life list records
    /// that iCloud sync duplicated.
    func updatesWidgetSnapshot() -> some View {
        modifier(WidgetSnapshotUpdater())
    }
}

private struct WidgetSnapshotUpdater: ViewModifier {
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SeenAnimal.seenAt, order: .reverse) private var records: [SeenAnimal]
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = Region.worldID
    /// Animal ids of the selected regions, loaded once per selection.
    @State private var regionAnimals: (key: String, ids: Set<Int>)?

    private static let recentCount = 3

    private struct Trigger: Equatable {
        let taxonIDs: [Int]
        let regionIDs: String
    }

    func body(content: Content) -> some View {
        content.task(id: Trigger(taxonIDs: records.map(\.taxonID), regionIDs: selectedRegionIDs)) {
            // Coalesce bursts of changes (an import, a sync) into one update.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            if Set(records.map(\.taxonID)).count != records.count {
                modelContext.mergeDuplicateRecords() // the query updates and runs this again
                return
            }
            await update()
        }
    }

    private func update() async {
        // The widget shows the animal life list; while the plant side is open it keeps the
        // last animal snapshot (the environment's library is the plant catalog then).
        guard WidgetStore.directory != nil, library.kingdom == .animals else { return }
        let records = records.filter { $0.group.kingdom == .animals }
        let regions = library.withoutNested(
            selectedRegionIDs.split(separator: ",").compactMap { library.regionsByID[String($0)] })
        let inRegion = await animalIDs(in: regions)
        guard !Task.isCancelled else { return }

        let seen = Set(records.map(\.taxonID))
        let recent = records.prefix(Self.recentCount).map {
            WidgetSnapshot.RecentAnimal(taxonID: $0.taxonID, name: $0.displayName, symbol: $0.group.symbol)
        }
        let snapshot = WidgetSnapshot(
            regionName: regions.isEmpty ? nil : RegionCatalog.displayName(for: regions),
            seenInRegion: inRegion.intersection(seen).count,
            totalInRegion: inRegion.count,
            lifeListCount: seen.count,
            recent: Array(recent))
        await Self.savePhotos(for: snapshot.recent.map(\.taxonID))
        WidgetStore.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.widgetKind)
    }

    private func animalIDs(in regions: [Region]) async -> Set<Int> {
        let key = regions.map(\.id).joined(separator: ",")
        if let regionAnimals, regionAnimals.key == key { return regionAnimals.ids }
        var ids: Set<Int> = []
        for region in regions {
            ids.formUnion(((try? await library.animals(in: region)) ?? []).map(\.id))
        }
        regionAnimals = (key, ids)
        return ids
    }

    /// Small copies of the recent animals' photos for the widget, which has no network
    /// access to the app's photo cache. Photos of animals no longer shown are removed.
    private static func savePhotos(for taxonIDs: [Int]) async {
        for id in taxonIDs {
            guard let target = WidgetStore.photoURL(taxonID: id),
                  !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)),
                  let media = await TaxonMediaService.shared.media(for: id),
                  let url = media.photoURL ?? media.thumbnailURL,
                  let image = await PhotoLoader.image(for: url) else { continue }
            let small = await Task.detached { Self.downscaled(image, to: 400).jpegData(compressionQuality: 0.8) }.value
            try? small?.write(to: target, options: .atomic)
        }
        guard let directory = WidgetStore.directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        let keep = Set(taxonIDs.compactMap { WidgetStore.photoURL(taxonID: $0)?.lastPathComponent })
        for file in files where file.lastPathComponent.hasPrefix("photo-") && !keep.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private nonisolated static func downscaled(_ image: UIImage, to side: CGFloat) -> UIImage {
        let scale = side / min(image.size.width, image.size.height)
        guard scale < 1 else { return image }
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
