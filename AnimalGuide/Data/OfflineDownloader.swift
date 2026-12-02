import Foundation
import Observation
import UIKit

/// Saves photos, descriptions and full Wikipedia articles of a region's animals on the device before a trip, so
/// lists and animal pages show them without a connection. The catalog, range maps and
/// trait data are bundled with the app and always work offline.
///
/// Owned by the app (not the sheet), so a download keeps going when the sheet closes.
@MainActor
@Observable
final class OfflineDownloader {
    enum Phase: Equatable {
        case idle
        case running
        case finished(saved: Int, failed: Int)
        case cancelled
    }

    private(set) var phase = Phase.idle
    /// Region being downloaded ("Kenya & Tanzania").
    private(set) var regionName = ""
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var failed = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { phase == .running }
    var fraction: Double { total > 0 ? Double(completed) / Double(total) : 0 }

    /// Rough sizes on disk, for the estimate shown before downloading.
    static let thumbnailBytes: Int64 = 9_000
    static let largePhotoBytes: Int64 = 90_000
    static let detailsBytes: Int64 = 4_000
    /// A compressed Wikipedia article (well-known animals 10–20 KB, many far less).
    static let articleBytes: Int64 = 8_000

    /// Parallel photo downloads (from iNaturalist's photo storage, not its API).
    private nonisolated static let photoConcurrency = 6
    private static let batchSize = 30

    /// Downloads details and list photos of `animals` (in order), and the large photo
    /// shown on animal pages too when `includeLargePhotos` is set.
    func start(animals: [Animal], includeLargePhotos: Bool, regionName: String) {
        task?.cancel()
        self.regionName = regionName
        completed = 0
        failed = 0
        total = animals.count
        phase = .running
        // The download stops when the app goes to the background: keep the screen on.
        UIApplication.shared.isIdleTimerDisabled = true

        let ids = animals.map(\.id)
        task = Task {
            for start in stride(from: 0, to: ids.count, by: Self.batchSize) {
                guard !Task.isCancelled else { break }
                let batch = Array(ids[start..<min(start + Self.batchSize, ids.count)])
                guard let media = await TaxonMediaService.shared.media(forBatch: batch) else {
                    failed += batch.count
                    completed += batch.count
                    continue
                }
                let urls = batch.flatMap { id -> [URL] in
                    guard let item = media[id] else { return [] }
                    return [item.thumbnailURL, includeLargePhotos ? item.photoURL : nil].compactMap { $0 }
                }
                async let articleFailures = Self.saveArticles(batch.map { ($0, media[$0]?.wikipediaURL) })
                let photoFailures = await Self.savePhotos(urls)
                _ = await articleFailures
                guard !Task.isCancelled else { break }
                failed += min(photoFailures, batch.count)
                completed += batch.count
            }
            // A cancelled task leaves the phase to whoever cancelled it: `cancel()`, or
            // `start` replacing it with a download of another region.
            guard !Task.isCancelled else { return }
            finish()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .cancelled
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func finish() {
        guard phase == .running else { return }
        phase = .finished(saved: completed - failed, failed: failed)
        task = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Saves the photos a few at a time; returns how many failed.
    private nonisolated static func savePhotos(_ urls: [URL]) async -> Int {
        await withTaskGroup(of: Bool.self) { group in
            var failures = 0
            var iterator = urls.makeIterator()
            for _ in 0..<photoConcurrency {
                guard let url = iterator.next() else { break }
                group.addTask { await PhotoLoader.save(url) }
            }
            for await saved in group {
                if !saved { failures += 1 }
                if let url = iterator.next() {
                    group.addTask { await PhotoLoader.save(url) }
                }
            }
            return failures
        }
    }

    /// Saves the Wikipedia articles two at a time (Wikipedia asks apps to keep requests
    /// modest); returns how many failed. An animal without an article is no failure.
    private nonisolated static func saveArticles(_ items: [(Int, URL?)]) async -> Int {
        await withTaskGroup(of: Bool.self) { group in
            var failures = 0
            var iterator = items.makeIterator()
            for _ in 0..<2 {
                guard let item = iterator.next() else { break }
                group.addTask { await WikipediaService.shared.save(taxonID: item.0, fallbackURL: item.1) }
            }
            for await saved in group {
                if !saved { failures += 1 }
                if let item = iterator.next() {
                    group.addTask { await WikipediaService.shared.save(taxonID: item.0, fallbackURL: item.1) }
                }
            }
            return failures
        }
    }

    /// How many of the animals already have their details saved (checked on disk).
    nonisolated static func savedCount(of taxonIDs: [Int]) -> Int {
        let language = ContentLanguage.preferred
        return taxonIDs.lazy.filter { OfflineCache.hasMedia(taxonID: $0, language: language) }.count
    }
}
