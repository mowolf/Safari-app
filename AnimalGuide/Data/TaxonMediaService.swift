import Foundation

/// Photo and short description for a taxon, fetched from the iNaturalist API.
struct TaxonMedia: Sendable, Hashable, Codable {
    let photoURL: URL?
    let thumbnailURL: URL?
    let photoAttribution: String?
    let summary: String?
    let wikipediaURL: URL?
    /// The taxon's photos on iNaturalist (about a dozen), the default photo first. Nil in
    /// details saved before the gallery existed.
    var photos: [TaxonPhoto]? = nil
}

/// One of a taxon's photos (the medium size; `TaxonPhoto.largeURL` is the full-screen size).
struct TaxonPhoto: Sendable, Hashable, Codable {
    let url: URL
    let attribution: String?
    /// iNaturalist licence code ("cc-by", "cc-by-nc" …); nil in details saved before it was kept.
    var license: String? = nil
}

/// Which photo licences the app shows. A photo without a licence is "all rights reserved"
/// and is never shown. Non-commercial licences (CC BY-NC …) are fine while the app earns no
/// money; set `allowsNonCommercial` to false before adding in-app purchases (see
/// DATA_LICENSES.md), and only CC0, CC BY and CC BY-SA photos remain.
enum PhotoLicensePolicy {
    static let allowsNonCommercial = true

    static func allows(_ code: String?) -> Bool {
        guard let code = code?.lowercased() else { return false }
        switch code {
        case "cc0", "pd", "cc-by", "cc-by-sa", "cc-by-nd": return true
        case "cc-by-nc", "cc-by-nc-sa", "cc-by-nc-nd": return allowsNonCommercial
        default: return false
        }
    }
}

/// Loads taxon photos lazily. Requests made within a short window are
/// coalesced into a single `/v1/taxa/{id,id,...}` call (up to 30 ids) and
/// spaced out to stay well within iNaturalist's API rate limits.
actor TaxonMediaService {
    static let shared = TaxonMediaService()

    private let session: URLSession
    private var cache: [Int: TaxonMedia] = [:]
    private var waiters: [Int: [CheckedContinuation<TaxonMedia?, Never>]] = [:]
    private var queue: [Int] = []
    private var flushTask: Task<Void, Never>?
    private var lastRequest = ContinuousClock.now - .seconds(10)

    private let batchSize = 30
    private let minimumInterval = Duration.milliseconds(1000)

    init(session: URLSession = .shared) {
        self.session = session
    }

    func media(for taxonID: Int) async -> TaxonMedia? {
        if let cached = cache[taxonID] { return cached }
        if let saved = OfflineCache.media(taxonID: taxonID, language: ContentLanguage.preferred) {
            cache[taxonID] = saved
            return saved
        }
        return await withCheckedContinuation { continuation in
            waiters[taxonID, default: []].append(continuation)
            if waiters[taxonID]?.count == 1 {
                queue.append(taxonID)
            }
            scheduleFlush()
        }
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        flushTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            await flush()
        }
    }

    /// Waits for the next free request slot. Slots are reserved before sleeping, so
    /// row requests and offline downloads together stay within the rate limit.
    private func waitForRequestSlot() async {
        let slot = max(ContinuousClock.now, lastRequest + minimumInterval)
        lastRequest = slot
        try? await Task.sleep(until: slot, clock: .continuous)
    }

    private func flush() async {
        await waitForRequestSlot()
        flushTask = nil
        // Newest requests first: those are the rows currently on screen.
        let batch = Array(queue.suffix(batchSize))
        queue.removeLast(batch.count)
        guard !batch.isEmpty else { return }
        if !queue.isEmpty { scheduleFlush() }

        let language = ContentLanguage.preferred
        let results = await fetch(batch, language: language)
        for id in batch {
            let media = results?[id]
            if let media {
                cache[id] = media
                OfflineCache.storeMedia(media, taxonID: id, language: language)
            }
            if results != nil, media == nil {
                // Known to have no media; remember so we don't ask again.
                cache[id] = TaxonMedia(photoURL: nil, thumbnailURL: nil, photoAttribution: nil, summary: nil, wikipediaURL: nil)
            }
            for waiter in waiters.removeValue(forKey: id) ?? [] {
                waiter.resume(returning: cache[id])
            }
        }
    }

    /// Details for up to `batchSize` taxa at once, for the offline download: saved ones
    /// come from the device, the rest from one API call. Nil if that call failed.
    func media(forBatch ids: [Int]) async -> [Int: TaxonMedia]? {
        let language = ContentLanguage.preferred
        var result: [Int: TaxonMedia] = [:]
        var missing: [Int] = []
        for id in ids {
            if let cached = cache[id] ?? OfflineCache.media(taxonID: id, language: language) {
                result[id] = cached
            } else {
                missing.append(id)
            }
        }
        guard !missing.isEmpty else { return result }
        for chunk in stride(from: 0, to: missing.count, by: batchSize).map({ Array(missing[$0..<min($0 + batchSize, missing.count)]) }) {
            await waitForRequestSlot()
            guard let fetched = await fetch(chunk, language: language) else { return nil }
            for id in chunk {
                let media = fetched[id] ?? TaxonMedia(photoURL: nil, thumbnailURL: nil, photoAttribution: nil,
                                                       summary: nil, wikipediaURL: nil)
                cache[id] = media
                OfflineCache.storeMedia(media, taxonID: id, language: language)
                result[id] = media
            }
        }
        return result
    }

    /// All photos of a taxon, for the full-screen viewer: the saved list, else loaded now.
    /// Empty when offline (or the taxon has no photos).
    func gallery(for taxonID: Int) async -> [TaxonPhoto] {
        let language = ContentLanguage.preferred
        if let photos = (cache[taxonID] ?? OfflineCache.media(taxonID: taxonID, language: language))?.photos {
            return photos
        }
        await waitForRequestSlot()
        guard let fetched = await fetch([taxonID], language: language), let media = fetched[taxonID] else { return [] }
        cache[taxonID] = media
        OfflineCache.storeMedia(media, taxonID: taxonID, language: language)
        return media.photos ?? []
    }

    /// Forgets the details loaded so far (the saved copies are cleared by `OfflineCache`).
    func clearCache() {
        cache.removeAll()
    }

    /// Returns nil on network failure so that a later request can retry.
    private func fetch(_ ids: [Int], language: String) async -> [Int: TaxonMedia]? {
        let list = ids.map(String.init).joined(separator: ",")
        // The locale makes iNaturalist return the Wikipedia summary in the user's language.
        guard let url = URL(string: "https://api.inaturalist.org/v1/taxa/\(list)?locale=\(language)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("AnimalGuide/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let decoded = try decoder.decode(TaxaResponse.self, from: data)
            var media: [Int: TaxonMedia] = [:]
            for taxon in decoded.results {
                // The default photo first, then the others; only licences the app may show.
                let candidates = [taxon.defaultPhoto].compactMap { $0 } + (taxon.taxonPhotos ?? []).map(\.photo)
                var photos: [TaxonPhoto] = []
                var thumbnailURL: URL?
                for photo in candidates where PhotoLicensePolicy.allows(photo.licenseCode) {
                    guard let url = photo.mediumUrl.flatMap(URL.init(string:)),
                          !photos.contains(where: { $0.url == url }) else { continue }
                    if photos.isEmpty { thumbnailURL = photo.squareUrl.flatMap(URL.init(string:)) }
                    photos.append(TaxonPhoto(url: url, attribution: photo.attribution, license: photo.licenseCode))
                }
                media[taxon.id] = TaxonMedia(
                    photoURL: photos.first?.url,
                    thumbnailURL: thumbnailURL,
                    photoAttribution: photos.first?.attribution,
                    summary: taxon.wikipediaSummary.map(Self.plainText),
                    wikipediaURL: taxon.wikipediaUrl.flatMap(URL.init(string:)),
                    photos: photos
                )
            }
            return media
        } catch {
            return nil
        }
    }

    private static func plainText(_ html: String) -> String {
        html.replacing(/<[^>]+>/, with: "")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct TaxaResponse: Decodable {
    struct Taxon: Decodable {
        struct Photo: Decodable {
            let mediumUrl: String?
            let squareUrl: String?
            let attribution: String?
            let licenseCode: String?
        }

        struct TaxonPhotoEntry: Decodable {
            let photo: Photo
        }

        let id: Int
        let defaultPhoto: Photo?
        let taxonPhotos: [TaxonPhotoEntry]?
        let wikipediaSummary: String?
        let wikipediaUrl: String?
    }

    let results: [Taxon]
}
