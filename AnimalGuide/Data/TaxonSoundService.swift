import Foundation

struct TaxonSound: Codable, Identifiable, Sendable {
    let id: Int
    let url: URL
    let attribution: String
    let license: String
    let observationID: Int

    var observationURL: URL {
        URL(string: "https://www.inaturalist.org/observations/\(observationID)")!
    }

    var isAllowed: Bool { MediaLicensePolicy.creativeCommonsLicenses.contains(license) }
}

struct TaxonSoundList: Codable, Sendable {
    let sounds: [TaxonSound]
    /// The next page starts below this observation ID. Nil once all pages have been read.
    let nextCursor: Int?
}

actor TaxonSoundService {
    static let shared = TaxonSoundService()

    private let session: URLSession
    private let pageSize = 100

    init(session: URLSession = .shared) {
        self.session = session
    }

    func sounds(for taxonID: Int, loadMore: Bool = false) async throws -> TaxonSoundList {
        let saved = OfflineCache.sounds(taxonID: taxonID)
        if let saved, !loadMore || saved.nextCursor == nil { return saved }

        let cursor = saved?.nextCursor
        let page = try await fetch(taxonIDs: [taxonID], below: cursor)
        // The regional download or another view may have updated this list during the request.
        if let current = OfflineCache.sounds(taxonID: taxonID),
           current.nextCursor == nil || current.nextCursor != cursor {
            return current
        }

        var sounds = saved?.sounds ?? []
        var seen = Set(sounds.map(\.id))
        sounds += page.soundsByTaxon[taxonID, default: []].filter { seen.insert($0.id).inserted }
        let list = TaxonSoundList(sounds: sounds, nextCursor: page.nextCursor)
        OfflineCache.storeSounds(list, taxonID: taxonID)
        return list
    }

    /// Read every page for a batch of animals. Complete lists, including animals without
    /// recordings, can be reused when a download is restarted.
    func allSounds(for taxonIDs: [Int]) async throws -> [Int: TaxonSoundList] {
        var lists: [Int: TaxonSoundList] = [:]
        var missing: [Int] = []
        for id in taxonIDs {
            if let saved = OfflineCache.sounds(taxonID: id), saved.nextCursor == nil {
                lists[id] = saved
            } else {
                missing.append(id)
            }
        }
        guard !missing.isEmpty else { return lists }

        var recordings: [Int: [TaxonSound]] = [:]
        var cursor: Int?
        repeat {
            let page = try await fetch(taxonIDs: missing, below: cursor)
            for (id, sounds) in page.soundsByTaxon {
                recordings[id, default: []].append(contentsOf: sounds)
            }
            cursor = page.nextCursor
        } while cursor != nil

        for id in missing {
            var seen: Set<Int> = []
            let sounds = recordings[id, default: []].filter { seen.insert($0.id).inserted }
            let list = TaxonSoundList(sounds: sounds, nextCursor: nil)
            OfflineCache.storeSounds(list, taxonID: id)
            lists[id] = list
        }
        return lists
    }

    private struct Page {
        let soundsByTaxon: [Int: [TaxonSound]]
        let nextCursor: Int?
    }

    private func fetch(taxonIDs: [Int], below cursor: Int?) async throws -> Page {
        var components = URLComponents(string: "https://api.inaturalist.org/v1/observations")!
        components.queryItems = [
            URLQueryItem(name: "taxon_id", value: taxonIDs.map { String($0) }.joined(separator: ",")),
            URLQueryItem(name: "sounds", value: "true"),
            URLQueryItem(name: "sound_license", value: MediaLicensePolicy.creativeCommonsLicenses.joined(separator: ",")),
            URLQueryItem(name: "per_page", value: String(pageSize)),
            URLQueryItem(name: "order_by", value: "id"),
            URLQueryItem(name: "order", value: "desc")
        ]
        if let cursor {
            components.queryItems?.append(URLQueryItem(name: "id_below", value: String(cursor)))
        }

        try Task.checkCancellation()
        await TaxonMediaService.shared.waitForRequestSlot()
        try Task.checkCancellation()
        let (data, response) = try await session.data(from: components.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let observations = try JSONDecoder().decode(Response.self, from: data).results
        if let cursor, let first = observations.first, first.id >= cursor {
            throw URLError(.badServerResponse)
        }

        let requested = Set(taxonIDs)
        var soundsByTaxon: [Int: [TaxonSound]] = [:]
        for observation in observations {
            guard let taxon = observation.taxon else { continue }
            let matches = requested.intersection([taxon.id] + (taxon.ancestorIDs ?? []))
            guard !matches.isEmpty else { continue }
            let sounds = observation.sounds.compactMap { $0.recording(observationID: observation.id) }
            for id in matches {
                soundsByTaxon[id, default: []].append(contentsOf: sounds)
            }
        }
        let nextCursor = observations.count == pageSize ? observations.last?.id : nil
        return Page(soundsByTaxon: soundsByTaxon, nextCursor: nextCursor)
    }

    private struct Response: Decodable {
        let results: [Observation]

        struct Observation: Decodable {
            let id: Int
            let taxon: Taxon?
            let sounds: [Recording]
        }

        struct Taxon: Decodable {
            let id: Int
            let ancestorIDs: [Int]?

            enum CodingKeys: String, CodingKey {
                case id
                case ancestorIDs = "ancestor_ids"
            }
        }

        struct Recording: Decodable {
            let id: Int
            let fileURL: String?
            let licenseCode: String?
            let attribution: String?
            let hidden: Bool?

            enum CodingKeys: String, CodingKey {
                case id, attribution, hidden
                case fileURL = "file_url"
                case licenseCode = "license_code"
            }

            func recording(observationID: Int) -> TaxonSound? {
                // An observation can contain a mix of licences. Check each recording,
                // even when the API already filtered the observation by sound licence.
                guard hidden != true,
                      let license = licenseCode?.lowercased(),
                      MediaLicensePolicy.creativeCommonsLicenses.contains(license),
                      let attribution = attribution?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !attribution.isEmpty,
                      let fileURL, let url = URL(string: fileURL), url.scheme == "https", url.host != nil else { return nil }
                return TaxonSound(id: id, url: url, attribution: attribution, license: license, observationID: observationID)
            }
        }
    }
}

enum SoundLoader {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// Playback and regional downloads use the same on-disk copy.
    static func file(for sound: TaxonSound) async throws -> URL {
        try Task.checkCancellation()
        guard sound.isAllowed else { throw URLError(.noPermissionsToReadFile) }
        let destination = OfflineCache.soundFile(for: sound)
        if FileManager.default.fileExists(atPath: destination.path()) { return destination }

        let (download, response) = try await session.download(from: sound.url)
        defer { try? FileManager.default.removeItem(at: download) }
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let size = try download.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw URLError(.badServerResponse)
        }
        do {
            try FileManager.default.moveItem(at: download, to: destination)
        } catch {
            // Another request for the same recording may have saved it first.
            guard FileManager.default.fileExists(atPath: destination.path()) else { throw error }
        }
        return destination
    }
}
