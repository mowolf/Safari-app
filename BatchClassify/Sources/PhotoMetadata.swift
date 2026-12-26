import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads the capture date, position and existing title/description of photo files, and writes
/// the identified species into them: embedded XMP and IPTC for JPEG, TIFF and PNG (the image
/// data is copied unchanged), embedded XMP for TIFF-based raw files such as NEF (see `RawXMP`),
/// and an XMP sidecar (`name.xmp`, as Lightroom and Capture One use) for anything else, or for
/// raw files when sidecars are chosen.
enum PhotoMetadata {
    struct Info: Sendable {
        var date: Date?
        var point: GeoPoint?
        var title: String?
        var description: String?
        var keywords: [String] = []
    }

    /// What to do with a title or description the photo already has.
    enum ExistingText: String, CaseIterable, Identifiable, Sendable {
        case append, replace, keep
        var id: String { rawValue }

        var title: String {
            switch self {
            case .append: "Add to it"
            case .replace: "Replace it"
            case .keep: "Keep it"
            }
        }
    }

    struct Fields: Sendable {
        /// "Lion (Panthera leo)".
        var text: String
        /// Already in an existing text when it contains this (re-runs don't add the name twice).
        var scientificName: String
        var keywords: [String]?
        var writeTitle = true
        var writeDescription = true
        var existing: ExistingText = .append
        /// What this tool wrote before (a corrected species): its text and keywords are
        /// swapped for the new ones, whatever `existing` says.
        var replacing: Candidate? = nil
    }

    enum Failure: LocalizedError {
        case unreadable, notWritten

        var errorDescription: String? {
            switch self {
            case .unreadable: "The file could not be read as an image."
            case .notWritten: "The metadata could not be written."
            }
        }
    }

    // MARK: Files

    static let rawExtensions: Set<String> = [
        "nef", "nrw", "cr2", "cr3", "crw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "dng",
        "srw", "3fr", "iiq", "rwl", "x3f", "erf", "mrw", "kdc", "dcr", "mos", "raw",
    ]
    /// Formats ImageIO rewrites without re-encoding the image.
    static let embeddableExtensions: Set<String> = ["jpg", "jpeg", "tif", "tiff", "png"]

    static func isPhoto(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if rawExtensions.contains(ext) || embeddableExtensions.contains(ext) { return true }
        guard ext != "xmp", let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image)
    }

    static func isRaw(_ url: URL) -> Bool {
        rawExtensions.contains(url.pathExtension.lowercased())
    }

    static func usesSidecar(_ url: URL) -> Bool {
        !embeddableExtensions.contains(url.pathExtension.lowercased())
    }

    /// `IMG_0001.NEF` → `IMG_0001.xmp`.
    static func sidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("xmp")
    }

    /// The photos among dropped files and folders (folders searched recursively), sorted by path.
    static func photos(in urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
            else { continue }
            if isDirectory.boolValue {
                let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let file = enumerator?.nextObject() as? URL {
                    if isPhoto(file) { result.append(file) }
                }
            } else if isPhoto(url) {
                result.append(url)
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    // MARK: Reading

    static func read(_ url: URL) -> Info {
        var info = Info()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return info }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            info.date = exifDate(exif[kCGImagePropertyExifDateTimeOriginal] as? String,
                                 offset: exif[kCGImagePropertyExifOffsetTimeOriginal] as? String)
        }
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] {
            info.point = point(gps)
        }
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            apply(metadata, to: &info)
        }
        // A sidecar (Lightroom, a geotagger) knows better than the raw file.
        if usesSidecar(url), let sidecar = sidecarMetadata(for: url) {
            apply(sidecar, to: &info, override: true)
        }
        return info
    }

    private static func apply(_ metadata: CGImageMetadata, to info: inout Info, override: Bool = false) {
        func string(_ path: String) -> String? {
            (CGImageMetadataCopyStringValueWithPath(metadata, nil, path as CFString) as String?)
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        if let title = string("dc:title"), override || info.title == nil { info.title = title }
        if let description = string("dc:description"), override || info.description == nil {
            info.description = description
        }
        if let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "dc:subject" as CFString),
           let values = CGImageMetadataTagCopyValue(tag) as? [CGImageMetadataTag] {
            let keywords = values.compactMap { CGImageMetadataTagCopyValue($0) as? String }
            if override || info.keywords.isEmpty { info.keywords = keywords }
        }
        if override || info.date == nil,
           let date = (string("exif:DateTimeOriginal") ?? string("photoshop:DateCreated")).flatMap(isoDate) {
            info.date = date
        }
        if override || info.point == nil,
           let latitude = string("exif:GPSLatitude").flatMap(xmpCoordinate),
           let longitude = string("exif:GPSLongitude").flatMap(xmpCoordinate) {
            info.point = GeoPoint(latitude: latitude, longitude: longitude)
        }
    }

    private static func sidecarMetadata(for url: URL) -> CGImageMetadata? {
        guard let data = try? Data(contentsOf: sidecarURL(for: url)) else { return nil }
        return CGImageMetadataCreateFromXMPData(data as CFData)
    }

    /// "2024:08:12 07:31:22" with an optional "+03:00"; without an offset, local time.
    private static func exifDate(_ text: String?, offset: String?) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let offset {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            if let date = formatter.date(from: text + offset) { return date }
        }
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: text)
    }

    /// XMP dates: "2024-08-12T07:31:22.40+03:00", "2024-08-12T07:31:22", "2024-08-12".
    private static func isoDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime],
        ] {
            formatter.formatOptions = options
            if let date = formatter.date(from: text) { return date }
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"] {
            local.dateFormat = format
            if let date = local.date(from: String(text.prefix(format.replacingOccurrences(of: "'", with: "").count))) {
                return date
            }
        }
        return nil
    }

    private static func point(_ gps: [CFString: Any]) -> GeoPoint? {
        guard var latitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
              var longitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue else { return nil }
        if (gps[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S" { latitude = -latitude }
        if (gps[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W" { longitude = -longitude }
        guard abs(latitude) <= 90, abs(longitude) <= 180, latitude != 0 || longitude != 0 else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }

    /// XMP coordinates: "1,24.3672S" (degrees, minutes), "1,24,22.03S" or a plain "-1.406".
    static func xmpCoordinate(_ text: String) -> Double? {
        var text = text.trimmingCharacters(in: .whitespaces)
        var sign = 1.0
        if let last = text.last, last.isLetter {
            if "SWsw".contains(last) { sign = -1 }
            text.removeLast()
        }
        let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty else { return nil }
        var value = parts[0]
        if parts.count > 1 { value += parts[1] / 60 }
        if parts.count > 2 { value += parts[2] / 3600 }
        return sign * value
    }

    // MARK: Images

    /// The photo for identification and review, upright and at most `maxPixels` on its long
    /// side. Raw files give their embedded preview (fast); tiny embedded thumbnails are skipped.
    static func image(of url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        func thumbnail(always: Bool) -> CGImage? {
            CGImageSourceCreateThumbnailAtIndex(source, 0, [
                always ? kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary)
        }
        if let preview = thumbnail(always: false), max(preview.width, preview.height) >= min(maxPixels, 1000) {
            return preview
        }
        return thumbnail(always: true)
    }

    // MARK: Writing

    /// Writes the species into the photo (or its sidecar); returns the file written.
    /// `rawSidecars`: raw files get a sidecar instead of having the XMP inside them changed.
    @discardableResult
    static func write(_ fields: Fields, to url: URL, rawSidecars: Bool = false) throws -> URL {
        if !usesSidecar(url), (try? embed(fields, in: url)) != nil { return url }
        if isRaw(url), !rawSidecars, (try? embedInRaw(fields, in: url)) != nil {
            // Lightroom and Capture One read a raw file's sidecar rather than its own XMP:
            // one that's there already gets the names too, so the two don't disagree.
            if FileManager.default.fileExists(atPath: sidecarURL(for: url).path(percentEncoded: false)) {
                try writeSidecar(fields, for: url)
            }
            return url
        }
        return try writeSidecar(fields, for: url)
    }

    /// The text for a field that may already have some.
    static func combined(_ old: String?, _ fields: Fields, separator: String) -> String? {
        guard let old, !old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fields.text }
        if let previous = fields.replacing, old.contains(previous.text) {
            return old.replacingOccurrences(of: previous.text, with: fields.text)
        }
        if old.localizedCaseInsensitiveContains(fields.scientificName) && fields.existing != .replace { return nil }
        switch fields.existing {
        case .keep: return nil
        case .replace: return fields.text
        case .append: return old + separator + fields.text
        }
    }

    /// Sets the fields on `metadata`, given what the photo had before.
    private static func set(_ fields: Fields, on metadata: CGMutableImageMetadata, old: Info) {
        if fields.writeTitle, let title = combined(old.title, fields, separator: " – ") {
            CGImageMetadataSetValueWithPath(metadata, nil, "dc:title[x-default]" as CFString, title as CFString)
        }
        if fields.writeDescription, let description = combined(old.description, fields, separator: "\n") {
            CGImageMetadataSetValueWithPath(metadata, nil, "dc:description[x-default]" as CFString,
                                            description as CFString)
        }
        if let keywords = fields.keywords {
            var all = old.keywords
            if let previous = fields.replacing {
                let stale = [previous.commonName, previous.scientificName].compactMap { $0 }
                    .filter { name in !keywords.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
                all.removeAll { keyword in stale.contains { $0.caseInsensitiveCompare(keyword) == .orderedSame } }
            }
            for keyword in keywords where !all.contains(where: { $0.caseInsensitiveCompare(keyword) == .orderedSame }) {
                all.append(keyword)
            }
            if all != old.keywords, let tag = CGImageMetadataTagCreate(
                kCGImageMetadataNamespaceDublinCore, kCGImageMetadataPrefixDublinCore, "subject" as CFString,
                .arrayUnordered, all as CFArray) {
                CGImageMetadataSetTagWithPath(metadata, nil, "dc:subject" as CFString, tag)
            }
        }
    }

    /// Rewrites a JPEG, TIFF or PNG with the new metadata merged in; the image data is copied
    /// as it is. ImageIO also writes the IPTC title and caption from the XMP ones.
    private static func embed(_ fields: Fields, in url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) else { throw Failure.unreadable }
        var old = Info()
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) { apply(metadata, to: &old) }
        let metadata = CGImageMetadataCreateMutable()
        set(fields, on: metadata, old: old)

        let temporary = url.deletingLastPathComponent()
            .appending(path: ".\(url.lastPathComponent).batchclassify-\(UUID().uuidString)")
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type, 1, nil) else {
            throw Failure.notWritten
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let options = [kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: true] as CFDictionary
        guard CGImageDestinationCopyImageSource(destination, source, options, nil) else { throw Failure.notWritten }
        // Keeps the original's creation date, permissions and Finder tags.
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }

    /// Adds the fields to the photo's XMP sidecar, creating it if needed; everything else in
    /// an existing sidecar (develop settings, ratings, GPS) stays.
    private static func writeSidecar(_ fields: Fields, for url: URL) throws -> URL {
        let sidecar = sidecarURL(for: url)
        var old = Info()
        let metadata: CGMutableImageMetadata
        if let data = try? Data(contentsOf: sidecar) {
            guard let existing = CGImageMetadataCreateFromXMPData(data as CFData) else { throw Failure.notWritten }
            metadata = try editableCopy(of: existing, packet: data)
            apply(existing, to: &old)
        } else {
            metadata = CGImageMetadataCreateMutable()
            // A new sidecar starts from what the raw file has, so an append doesn't drop it.
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let embedded = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
                apply(embedded, to: &old)
            }
        }
        set(fields, on: metadata, old: old)
        guard let xmp = CGImageMetadataCreateXMPData(metadata, nil) else { throw Failure.notWritten }
        try (xmp as Data).write(to: sidecar, options: .atomic)
        return sidecar
    }

    /// Puts the fields into the XMP packet inside a TIFF-based raw file; everything else in
    /// the packet (rating, creator tool, …) stays.
    private static func embedInRaw(_ fields: Fields, in url: URL) throws {
        var old = Info()
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let embedded = CGImageSourceCopyMetadataAtIndex(source, 0, nil) {
            apply(embedded, to: &old)
        }
        let metadata: CGMutableImageMetadata
        if let packet = try RawXMP.packet(in: url) {
            guard let existing = CGImageMetadataCreateFromXMPData(packet as CFData) else { throw Failure.notWritten }
            metadata = try editableCopy(of: existing, packet: packet)
        } else {
            metadata = CGImageMetadataCreateMutable()
        }
        set(fields, on: metadata, old: old)
        guard let xmp = CGImageMetadataCreateXMPData(metadata, nil) else { throw Failure.notWritten }
        try RawXMP.write(xmp as Data, into: url)
    }

    /// A copy of parsed XMP to change and write back.
    private static func editableCopy(of existing: CGImageMetadata, packet: Data) throws -> CGMutableImageMetadata {
        guard let metadata = CGImageMetadataCreateMutableCopy(existing) else { throw Failure.notWritten }
        // ImageIO reads exif:DateTimeOriginal as photoshop:DateCreated and would drop it.
        if String(decoding: packet, as: UTF8.self).contains("exif:DateTimeOriginal"),
           CGImageMetadataCopyStringValueWithPath(existing, nil, "exif:DateTimeOriginal" as CFString) == nil,
           let date = CGImageMetadataCopyStringValueWithPath(existing, nil, "photoshop:DateCreated" as CFString),
           let tag = CGImageMetadataTagCreate(kCGImageMetadataNamespaceExif, kCGImageMetadataPrefixExif,
                                              "DateTimeOriginal" as CFString, .string, date) {
            CGImageMetadataSetTagWithPath(metadata, nil, "exif:DateTimeOriginal" as CFString, tag)
        }
        return metadata
    }
}
