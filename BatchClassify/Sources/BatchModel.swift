import AppKit
import Foundation
import Observation
import Vision

/// Which catalogs to search.
enum SearchMode: String, CaseIterable, Identifiable {
    case animals, plants, both
    var id: String { rawValue }

    var title: String {
        switch self {
        case .animals: "Animals"
        case .plants: "Plants & Fungi"
        case .both: "Both"
        }
    }

    var kingdoms: [Kingdom] {
        switch self {
        case .animals: [.animals]
        case .plants: [.plants]
        case .both: [.animals, .plants]
        }
    }
}

/// Whether names are written on their own or only after a look.
enum Workflow: String, CaseIterable, Identifiable {
    case automatic, review
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Write sure matches"
        case .review: "Review every photo"
        }
    }
}

/// A suggested species with its names in the chosen language.
struct Candidate: Identifiable, Sendable, Hashable {
    let taxonID: Int
    let kingdom: Kingdom
    let probability: Double
    var commonName: String?
    var scientificName: String
    var id: Int { taxonID }

    /// "Lion (Panthera leo)", or the scientific name alone.
    var text: String {
        commonName.map { "\($0) (\(scientificName))" } ?? scientificName
    }
}

@MainActor
@Observable
final class BatchItem: Identifiable {
    enum Status: Equatable {
        case waiting
        case working
        /// The Vision check found no animal (or plant) in the photo.
        case noSubject
        /// Suggestions, but none clear enough to write without a look.
        case uncertain
        case needsReview
        case writing
        case written
        case skipped
        case failed(String)

        var title: String {
            switch self {
            case .waiting: "Waiting"
            case .working: "Identifying…"
            case .noSubject: "No animal or plant found"
            case .uncertain: "Uncertain – review"
            case .needsReview: "To review"
            case .writing: "Writing…"
            case .written: "Written"
            case .skipped: "Skipped"
            case .failed(let message): message
            }
        }

        var isReviewable: Bool { self == .needsReview || self == .uncertain }
    }

    let id = UUID()
    let url: URL
    var status: Status = .waiting
    var thumbnail: NSImage?
    var info: PhotoMetadata.Info?
    var candidates: [Candidate] = []
    /// Index of the candidate to write (the best one unless picked otherwise in review).
    var chosen = 0
    /// BioCLIP's own verdict (`PhotoIdentification.isClearMatch`).
    var isClearMatch = false
    /// The file the names were written to (the photo or its sidecar).
    var writtenTo: URL?
    /// The species written into the file, to swap it if it is corrected in Review.
    var written: Candidate?
    /// Sent to Review from the list: shown before the others (the latest first).
    var reviewPriority = 0

    init(url: URL) {
        self.url = url
    }

    var best: Candidate? { candidates.first }
    var selected: Candidate? { candidates.indices.contains(chosen) ? candidates[chosen] : nil }
}

@MainActor
@Observable
final class BatchModel {
    private(set) var items: [BatchItem] = []
    private(set) var isRunning = false
    private(set) var loadError: String?

    // Settings, kept between launches.
    var mode: SearchMode = .animals { didSet { save(mode.rawValue, "mode"); libraries = [:] } }
    var workflow: Workflow = .automatic { didSet { save(workflow.rawValue, "workflow") } }
    /// Lowest probability (0...1) written without review.
    var threshold = 0.8 { didSet { save(threshold, "threshold") } }
    var languageCode = "en" { didSet { save(languageCode, "language"); libraries = [:]; Task { await refreshNames() } } }
    var writeTitle = true { didSet { save(writeTitle, "writeTitle") } }
    var writeDescription = true { didSet { save(writeDescription, "writeDescription") } }
    var writeKeywords = false { didSet { save(writeKeywords, "writeKeywords") } }
    var existingText: PhotoMetadata.ExistingText = .append { didSet { save(existingText.rawValue, "existingText") } }
    /// Raw files get an XMP sidecar instead of the names inside them.
    var rawSidecars = false { didSet { save(rawSidecars, "rawSidecars") } }
    /// Skip photos where the Vision framework sees no animal (or plant).
    var requireSubject = true { didSet { save(requireSubject, "requireSubject") } }

    private var libraries: [Kingdom: AnimalLibrary] = [:]
    private var runTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: "mode").flatMap(SearchMode.init(rawValue:)) ?? .animals
        workflow = defaults.string(forKey: "workflow").flatMap(Workflow.init(rawValue:)) ?? .automatic
        threshold = defaults.object(forKey: "threshold") as? Double ?? 0.8
        languageCode = defaults.string(forKey: "language") ?? "en"
        writeTitle = defaults.object(forKey: "writeTitle") as? Bool ?? true
        writeDescription = defaults.object(forKey: "writeDescription") as? Bool ?? true
        writeKeywords = defaults.object(forKey: "writeKeywords") as? Bool ?? false
        existingText = defaults.string(forKey: "existingText").flatMap(PhotoMetadata.ExistingText.init(rawValue:)) ?? .append
        requireSubject = defaults.object(forKey: "requireSubject") as? Bool ?? true
        rawSidecars = defaults.object(forKey: "rawSidecars") as? Bool ?? false
        Task { await SpeciesClassifier.shared.prepare() }
    }

    private func save(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    // MARK: Items

    var reviewQueue: [BatchItem] {
        let queue = items.filter { $0.status.isReviewable }
        guard queue.contains(where: { $0.reviewPriority > 0 }) else { return queue }
        // Stable: otherwise in list order.
        return queue.enumerated().sorted {
            ($0.element.reviewPriority, -$0.offset) > ($1.element.reviewPriority, -$1.offset)
        }.map(\.element)
    }
    private var reviewRequests = 0
    var doneCount: Int { items.filter { $0.status != .waiting && $0.status != .working }.count }
    var writtenCount: Int { items.filter { $0.status == .written }.count }
    var waitingCount: Int { items.filter { $0.status == .waiting }.count }

    /// Adds dropped or opened files and folders (photos only, each once).
    func add(_ urls: [URL]) {
        let known = Set(items.map { $0.url.standardizedFileURL })
        let new = PhotoMetadata.photos(in: urls).filter { !known.contains($0.standardizedFileURL) }
        items += new.map(BatchItem.init(url:))
        if !new.isEmpty { start() }
    }

    func remove(_ ids: Set<BatchItem.ID>) {
        items.removeAll { ids.contains($0.id) && $0.status != .working && $0.status != .writing }
    }

    func clear() {
        stop()
        items.removeAll()
    }

    /// Identifies failed and skipped photos again (e.g. after changing the mode).
    func retry(_ ids: Set<BatchItem.ID>) {
        for item in items where ids.contains(item.id) {
            switch item.status {
            case .failed, .skipped, .noSubject, .uncertain, .needsReview:
                item.status = .waiting
                item.candidates = []
                item.chosen = 0
            default: break
            }
        }
        start()
    }

    // MARK: Running

    func start() {
        guard runTask == nil, waitingCount > 0 else { return }
        isRunning = true
        runTask = Task {
            await run()
            runTask = nil
            isRunning = false
        }
    }

    func stop() {
        runTask?.cancel()
    }

    private func loadedLibraries(_ kingdoms: [Kingdom]) throws -> [AnimalLibrary] {
        try kingdoms.map { kingdom in
            if let library = libraries[kingdom] { return library }
            let library = try AnimalLibrary(kingdom: kingdom, languageCode: languageCode)
            libraries[kingdom] = library
            return library
        }
    }

    private func run() async {
        while !Task.isCancelled, let item = items.first(where: { $0.status == .waiting }) {
            item.status = .working
            await process(item)
            if item.status == .working { item.status = .waiting } // stopped midway
            #if DEBUG
            print(item.url.lastPathComponent, item.status.title, item.candidates.prefix(3).map {
                "\($0.text) \(Int($0.probability * 100))%"
            }, "clear:", item.isClearMatch)
            fflush(stdout)
            #endif
        }
    }

    private struct Prepared: @unchecked Sendable {
        var info: PhotoMetadata.Info
        var image: CGImage?
        var thumbnail: CGImage?
        var contents: NaturePhotoContents?
    }

    private func process(_ item: BatchItem) async {
        let url = item.url
        let prepared = await Task.detached(priority: .userInitiated) {
            let image = PhotoMetadata.image(of: url, maxPixels: 1600)
            return Prepared(info: PhotoMetadata.read(url), image: image,
                            thumbnail: image.flatMap { Self.scaled($0, maxPixels: 160) },
                            contents: image.flatMap(Self.contents))
        }.value
        item.info = prepared.info
        item.thumbnail = prepared.thumbnail.map { NSImage(cgImage: $0, size: .zero) }
        guard let image = prepared.image else {
            item.status = .failed("Can't read this file")
            return
        }

        // The Vision check: which of the chosen catalogs the photo seems to show.
        var kingdoms = mode.kingdoms
        if requireSubject, let contents = prepared.contents {
            kingdoms = kingdoms.filter(contents.shows)
            if kingdoms.isEmpty {
                item.status = .noSubject
                return
            }
        }

        do {
            let libraries = try loadedLibraries(kingdoms)
            let context = PhotoIdentification.Context(point: prepared.info.point, date: prepared.info.date)
            let results = try await PhotoIdentification.identify(image, context: context, libraries: libraries,
                                                                 limit: 5)
            guard !Task.isCancelled else { return }
            item.candidates = await candidates(for: results)
            item.chosen = 0
            item.isClearMatch = PhotoIdentification.isClearMatch(results)
        } catch {
            item.status = .failed(error.localizedDescription)
            return
        }

        guard let best = item.best else {
            item.status = .uncertain
            return
        }
        if workflow == .review {
            item.status = .needsReview
        } else if item.isClearMatch, best.probability >= threshold {
            await write(item)
        } else {
            item.status = .uncertain
        }
        if item.status.isReviewable { prefetchPhotos(of: item) }
    }

    /// Loads the suggestions' iNaturalist photo lists ahead of the review (the service asks
    /// for several species in one request and keeps to iNaturalist's rate limit).
    private func prefetchPhotos(of item: BatchItem) {
        for candidate in item.candidates {
            Task { _ = await TaxonMediaService.shared.media(for: candidate.taxonID) }
        }
    }

    /// Puts photos back into Review, e.g. to compare a written or skipped one again.
    func review(_ ids: Set<BatchItem.ID>) {
        for item in items where ids.contains(item.id) && !item.candidates.isEmpty {
            switch item.status {
            case .written, .skipped, .uncertain, .needsReview:
                item.status = .needsReview
                reviewRequests += 1
                item.reviewPriority = reviewRequests
                prefetchPhotos(of: item)
            default: break
            }
        }
    }

    private func candidates(for results: [PhotoIdentification.Result]) async -> [Candidate] {
        var candidates: [Candidate] = []
        for result in results {
            let animal = try? await libraries[result.kingdom]?.animal(id: result.taxonID)
            guard let animal else { continue }
            candidates.append(Candidate(taxonID: result.taxonID, kingdom: result.kingdom,
                                        probability: result.probability, commonName: animal.commonName,
                                        scientificName: animal.scientificName))
        }
        return candidates
    }

    /// Looks the names up again in the newly chosen language.
    private func refreshNames() async {
        for item in items where !item.candidates.isEmpty && item.status != .written {
            var updated: [Candidate] = []
            for candidate in item.candidates {
                var candidate = candidate
                if let library = try? loadedLibraries([candidate.kingdom]).first,
                   let animal = try? await library.animal(id: candidate.taxonID) {
                    candidate.commonName = animal.commonName
                }
                updated.append(candidate)
            }
            item.candidates = updated
        }
    }

    // MARK: Review and writing

    func accept(_ item: BatchItem) {
        Task { await write(item) }
    }

    func skip(_ item: BatchItem) {
        guard item.status != .writing else { return }
        item.status = .skipped
    }

    private func write(_ item: BatchItem) async {
        guard let candidate = item.selected else { return }
        let fields = PhotoMetadata.Fields(
            text: candidate.text, scientificName: candidate.scientificName,
            keywords: writeKeywords ? [candidate.commonName, candidate.scientificName].compactMap { $0 } : nil,
            writeTitle: writeTitle, writeDescription: writeDescription, existing: existingText,
            replacing: item.written.flatMap { $0 == candidate ? nil : $0 })
        item.status = .writing
        let url = item.url
        let rawSidecars = rawSidecars
        do {
            item.writtenTo = try await Task.detached {
                try PhotoMetadata.write(fields, to: url, rawSidecars: rawSidecars)
            }.value
            item.status = .written
            item.written = candidate
            // What the file says now, for the list.
            item.info = await Task.detached { PhotoMetadata.read(url) }.value
        } catch {
            item.status = .failed(error.localizedDescription)
        }
    }

    // MARK: Images

    nonisolated private static func contents(_ image: CGImage) -> NaturePhotoContents? {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let observations = request.results else { return nil }
        return NaturePhotoContents(labels: observations.map { ($0.identifier, $0.confidence) })
    }

    nonisolated static func scaled(_ image: CGImage, maxPixels: Int) -> CGImage? {
        let scale = min(1, Double(maxPixels) / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
