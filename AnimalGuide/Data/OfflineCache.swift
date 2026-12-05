import Foundation
import CryptoKit
import UIKit

/// iNaturalist photos and sounds, their details and Wikipedia articles are
/// saved on the device after loading once, so they show again later, also offline.
/// They live in Application Support rather than Caches so iOS does not purge them;
/// Settings shows their size and can clear them.
enum OfflineCache {
    static let directory: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "OfflineCache", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    private static func subdirectory(_ name: String) -> URL {
        let url = directory.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Photos

    private static func imageFile(for url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return subdirectory("Photos").appending(path: hash)
    }

    static func imageData(for url: URL) -> Data? {
        try? Data(contentsOf: imageFile(for: url))
    }

    static func hasImage(for url: URL) -> Bool {
        FileManager.default.fileExists(atPath: imageFile(for: url).path())
    }

    @discardableResult
    static func storeImage(_ data: Data, for url: URL) -> Bool {
        guard !data.isEmpty else { return false }
        return write(data, to: imageFile(for: url))
    }

    // MARK: Photo details

    private static func mediaFile(taxonID: Int, language: String) -> URL {
        subdirectory("Media").appending(path: "\(taxonID)-\(language).json")
    }

    static func media(taxonID: Int, language: String) -> TaxonMedia? {
        guard let data = try? Data(contentsOf: mediaFile(taxonID: taxonID, language: language)) else { return nil }
        return try? JSONDecoder().decode(TaxonMedia.self, from: data)
    }

    static func storeMedia(_ media: TaxonMedia, taxonID: Int, language: String) {
        guard let data = try? JSONEncoder().encode(media) else { return }
        try? data.write(to: mediaFile(taxonID: taxonID, language: language), options: .atomic)
    }

    // MARK: Sounds

    static func soundFile(for sound: TaxonSound) -> URL {
        let file = subdirectory("Sounds").appending(path: "\(sound.id)")
        let ext = sound.url.pathExtension
        return ext.isEmpty ? file : file.appendingPathExtension(ext)
    }

    private static func soundListFile(taxonID: Int) -> URL {
        subdirectory("SoundLists").appending(path: "\(taxonID).json")
    }

    static func sounds(taxonID: Int) -> TaxonSoundList? {
        guard let data = try? Data(contentsOf: soundListFile(taxonID: taxonID)) else { return nil }
        return try? JSONDecoder().decode(TaxonSoundList.self, from: data)
    }

    static func storeSounds(_ list: TaxonSoundList, taxonID: Int) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: soundListFile(taxonID: taxonID), options: .atomic)
    }

    static func hasAllSounds(taxonID: Int) -> Bool {
        guard let list = sounds(taxonID: taxonID), list.nextCursor == nil else { return false }
        return list.sounds.lazy.filter(\.isAllowed).allSatisfy {
            FileManager.default.fileExists(atPath: soundFile(for: $0).path())
        }
    }

    // MARK: Wikipedia articles

    /// Saved per taxon and preferred language (the article may be the English one when
    /// there is none in that language). Compressed: a long article is 10–20 KB.
    private static func articleFile(taxonID: Int, language: String) -> URL {
        subdirectory("Articles").appending(path: "\(taxonID)-\(language).lzfse")
    }

    static func article(taxonID: Int, language: String) -> WikipediaArticle? {
        guard let compressed = try? Data(contentsOf: articleFile(taxonID: taxonID, language: language)),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return try? JSONDecoder().decode(WikipediaArticle.self, from: data)
    }

    static func hasArticle(taxonID: Int, language: String) -> Bool {
        let file = articleFile(taxonID: taxonID, language: language)
        let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return (size ?? 0) > 0
    }

    private static func articleMissingFile(taxonID: Int, language: String) -> URL {
        articleFile(taxonID: taxonID, language: language).appendingPathExtension("missing")
    }

    static func isArticleMissing(taxonID: Int, language: String) -> Bool {
        FileManager.default.fileExists(atPath: articleMissingFile(taxonID: taxonID, language: language).path())
    }

    static func storeArticleMissing(taxonID: Int, language: String) -> Bool {
        write(Data(), to: articleMissingFile(taxonID: taxonID, language: language))
    }

    @discardableResult
    static func storeArticle(_ article: WikipediaArticle, taxonID: Int, language: String) -> Bool {
        guard let data = try? JSONEncoder().encode(article),
              let compressed = try? (data as NSData).compressed(using: .lzfse) as Data else { return false }
        return write(compressed, to: articleFile(taxonID: taxonID, language: language))
    }

    private static func write(_ data: Data, to file: URL) -> Bool {
        do {
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: Size / clearing

    /// Bytes used on disk.
    static func size() -> Int64 {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// Deletes everything saved, including the in-memory copies.
    static func clear() async {
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in contents {
            try? FileManager.default.removeItem(at: url)
        }
        PhotoLoader.clearMemory()
        URLCache.shared.removeAllCachedResponses()
        await TaxonMediaService.shared.clearCache()
        await WikipediaService.shared.clearMemory()
    }
}

/// Loads photos from memory, then the offline cache, then the network (saving the result).
enum PhotoLoader {
    nonisolated(unsafe) private static let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil // saved by OfflineCache instead
        return URLSession(configuration: configuration)
    }()

    static func cachedImage(for url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    static func image(for url: URL) async -> UIImage? {
        if let image = cachedImage(for: url) { return image }
        var data = OfflineCache.imageData(for: url)
        var isNew = false
        if data == nil {
            do {
                let (downloaded, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                data = downloaded
            } catch {
                return nil
            }
            isNew = true
        }
        guard let data, let decoded = UIImage(data: data) else { return nil }
        if isNew { OfflineCache.storeImage(data, for: url) }
        let image = await decoded.byPreparingForDisplay() ?? decoded
        memory.setObject(image, forKey: url as NSURL)
        return image
    }

    /// Saves a photo on the device without decoding it (for the offline download).
    /// Returns false if it could not be downloaded.
    static func save(_ url: URL) async -> Bool {
        if OfflineCache.hasImage(for: url) { return true }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
            return OfflineCache.storeImage(data, for: url)
        } catch {
            return false
        }
    }

    static func clearMemory() {
        memory.removeAllObjects()
    }
}
