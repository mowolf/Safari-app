import Foundation
import SwiftUI

struct TaxonSound: Identifiable, Sendable, Hashable {
    let id: Int
    let url: URL
    let attribution: String
    let license: String
    /// The iNaturalist observation, or minus the Xeno-canto number for recordings from
    /// Xeno-canto (`DataPipeline/xeno_canto.py`).
    let observationID: Int
    /// The recording's page in archives whose pages a number can't address (the Animal Sound
    /// Archive, `DataPipeline/animal_sound_archive.py`); nil otherwise.
    var pageURL: URL? = nil

    /// Recordings not from iNaturalist (`xeno_canto.py`, `animal_sound_archive.py`) have
    /// negative ids.
    var isFromINaturalist: Bool { observationID >= 0 }
    var isXenoCanto: Bool { observationID < 0 && pageURL == nil }

    var observationURL: URL {
        if let pageURL { return pageURL }
        return isXenoCanto ? URL(string: "https://xeno-canto.org/\(-observationID)")!
            : URL(string: "https://www.inaturalist.org/observations/\(observationID)")!
    }

    /// The link under the recording, naming where it comes from.
    var sourceLinkTitle: LocalizedStringKey {
        if pageURL != nil { return "Open in Animal Sound Archive" }
        return isXenoCanto ? "Open in Xeno-canto" : "Open in iNaturalist"
    }

    var isAllowed: Bool { MediaLicensePolicy.creativeCommonsLicenses.contains(license) }
}

/// A species' bundled recordings (`taxon_sound`, written by `DataPipeline/inat_sounds.py`):
/// up to 20, all of them for rarely recorded species, else the most faved ones.
struct TaxonSounds: Sendable {
    let sounds: [TaxonSound]
    /// iNaturalist observations with a Creative Commons recording, often more than are bundled.
    let observationCount: Int

    /// The recordings the licence policy allows to play.
    var playable: [TaxonSound] { sounds.filter(\.isAllowed) }

    /// Recordings an offline pack saves: the first two, the ones an animal page shows before
    /// "Show More Sounds". Saving all of them would cost gigabytes for a region's birds.
    static let offlineCount = 2
    var offline: [TaxonSound] { Array(playable.prefix(Self.offlineCount)) }

    /// iNaturalist has recordings beyond the bundled ones.
    var hasMoreOnINaturalist: Bool {
        observationCount > Set(sounds.filter(\.isFromINaturalist).map(\.observationID)).count
    }

    static func iNaturalistURL(taxonID: Int) -> URL {
        URL(string: "https://www.inaturalist.org/observations?taxon_id=\(taxonID)&sounds=true")!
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
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) { return destination }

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
            guard FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) else { throw error }
        }
        return destination
    }
}
