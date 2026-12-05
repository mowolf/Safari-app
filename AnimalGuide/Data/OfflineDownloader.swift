import Foundation
import Observation
import UIKit

/// Saves photos, sounds, descriptions and Wikipedia articles for a region's animals, so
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

    /// Saves details and list photos in animal order. The options also enable large
    /// photos and complete recording lists with their audio files.
    func start(animals: [Animal], includeLargePhotos: Bool, includeSounds: Bool, regionName: String) {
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
                async let photoFailures = Self.savePhotoPack(batch, includeLargePhotos: includeLargePhotos)
                let soundFailures = includeSounds ? await Self.saveSoundPack(batch) : []
                let failures = (await photoFailures).union(soundFailures)
                guard !Task.isCancelled else { break }
                failed += failures.count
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

    private nonisolated static func savePhotoPack(_ ids: [Int], includeLargePhotos: Bool) async -> Set<Int> {
        guard let media = await TaxonMediaService.shared.media(forBatch: ids) else { return Set(ids) }
        guard !Task.isCancelled else { return [] }
        let files = ids.flatMap { id -> [(Int, URL)] in
            guard let item = media[id] else { return [] }
            return [item.thumbnailURL, includeLargePhotos ? item.photoURL : nil].compactMap { $0 }.map { (id, $0) }
        }
        async let articles: Int = saveArticles(ids.map { ($0, media[$0]?.wikipediaURL) })
        let failures = await saveFiles(files, concurrency: photoConcurrency, save: PhotoLoader.save)
        _ = await articles
        return failures
    }

    private nonisolated static func saveSoundPack(_ ids: [Int]) async -> Set<Int> {
        guard let lists = try? await TaxonSoundService.shared.allSounds(for: ids) else { return Set(ids) }
        let files = ids.flatMap { id in
            (lists[id]?.sounds ?? []).filter(\.isAllowed).map { (id, $0) }
        }
        return await saveFiles(files, concurrency: 3) { sound in
            (try? await SoundLoader.file(for: sound)) != nil
        }
    }

    /// Keeps a bounded number of file downloads in flight and counts each failed animal once.
    private nonisolated static func saveFiles<File: Sendable>(
        _ files: [(Int, File)], concurrency: Int, save: @escaping @Sendable (File) async -> Bool
    ) async -> Set<Int> {
        await withTaskGroup(of: Int?.self) { group in
            var failures: Set<Int> = []
            var iterator = files.makeIterator()
            for _ in 0..<concurrency {
                guard let (id, file) = iterator.next() else { break }
                group.addTaskUnlessCancelled { await save(file) ? nil : id }
            }
            for await failedID in group {
                if let failedID { failures.insert(failedID) }
                if !Task.isCancelled, let (id, file) = iterator.next() {
                    group.addTaskUnlessCancelled { await save(file) ? nil : id }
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

    /// How many animals have saved details and, if selected, all their recordings.
    nonisolated static func savedCount(of taxonIDs: [Int], includeSounds: Bool) -> Int {
        let language = ContentLanguage.preferred
        return taxonIDs.lazy.filter {
            OfflineCache.hasMedia(taxonID: $0, language: language)
                && (!includeSounds || OfflineCache.hasAllSounds(taxonID: $0))
        }.count
    }
}
