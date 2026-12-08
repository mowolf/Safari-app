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
    /// Parallel recording downloads (static files, like the photos).
    private nonisolated static let soundConcurrency = 4
    private static let batchSize = 30
    /// Average iNaturalist recording: a sample of 200 had a median of 0.56 MB, but the
    /// uncompressed WAV files (about 40 %) raise the mean to about 1.5 MB.
    static let soundBytes: Int64 = 1_500_000

    /// Saves details and list photos in animal order. The options also enable large
    /// photos and the audio files of each animal's first recordings.
    func start(animals: [Animal], includeLargePhotos: Bool, includeSounds: Bool, regionName: String,
               library: AnimalLibrary) {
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
                var soundFailures: Set<Int> = []
                if includeSounds {
                    // The recording lists are bundled: no API request before the files.
                    let lists = try? await library.sounds(for: batch)
                    soundFailures = await Self.saveSoundPack(batch, lists: lists)
                }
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
        let files = ids.flatMap { id in
            photoURLs(media[id], includeLargePhotos: includeLargePhotos).map { (id, $0) }
        }
        let articles = ids.map { id in (id, (id, media[id]?.wikipediaURL)) }
        async let articleFailures = saveFiles(articles, concurrency: 2) { item in
            await WikipediaService.shared.save(taxonID: item.0, fallbackURL: item.1)
        }
        let photoFailures = await saveFiles(files, concurrency: photoConcurrency, save: PhotoLoader.save)
        let language = ContentLanguage.preferred
        let missingDetails = ids.filter { OfflineCache.media(taxonID: $0, language: language) == nil }
        return photoFailures.union(await articleFailures).union(missingDetails)
    }

    private nonisolated static func saveSoundPack(_ ids: [Int], lists: [Int: TaxonSounds]?) async -> Set<Int> {
        guard let lists else { return Set(ids) }
        let files = ids.flatMap { id in
            (lists[id]?.offline ?? []).filter { !OfflineCache.hasSoundFile(for: $0) }.map { (id, $0) }
        }
        return await saveFiles(files, concurrency: soundConcurrency) { sound in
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

    private nonisolated static func photoURLs(_ media: TaxonMedia?, includeLargePhotos: Bool) -> [URL] {
        guard let media else { return [] }
        return [media.thumbnailURL, includeLargePhotos ? media.photoURL : nil].compactMap { $0 }
    }

    /// Count animals whose selected files are present or confirmed unavailable at the source.
    /// `sounds` holds the recording lists when sounds are included, else nil.
    nonisolated static func savedCount(of taxonIDs: [Int], includeLargePhotos: Bool,
                                       sounds: [Int: TaxonSounds]?) -> Int {
        let language = ContentLanguage.preferred
        return taxonIDs.lazy.filter { id in
            guard let media = OfflineCache.media(taxonID: id, language: language),
                  photoURLs(media, includeLargePhotos: includeLargePhotos).allSatisfy(OfflineCache.hasImage(for:)) else {
                return false
            }
            let articleChecked = OfflineCache.hasArticle(taxonID: id, language: language)
                || OfflineCache.isArticleMissing(taxonID: id, language: language)
            let soundsSaved = sounds.map { ($0[id]?.offline ?? []).allSatisfy(OfflineCache.hasSoundFile(for:)) } ?? true
            return articleChecked && soundsSaved
        }.count
    }
}
