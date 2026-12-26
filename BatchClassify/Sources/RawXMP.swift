import Foundation
import ImageIO

/// Reads and writes the XMP packet inside TIFF-based raw files (NEF, NRW, CR2, ARW, DNG, PEF,
/// SRW, …), which ImageIO can read but not write.
///
/// The file is not rewritten: the new packet is appended at the end and IFD0's XMP entry
/// (tag 700) is pointed at it. When IFD0 has no such entry, a copy of IFD0 with one added is
/// appended and the header points at it. Nothing else moves, so every offset in the file
/// (image data, Exif, GPS, maker notes) stays valid. A packet this tool appended before is
/// overwritten in place, so correcting a photo doesn't make it grow.
enum RawXMP {
    enum Failure: Error {
        case notTIFF, damaged
    }

    private static let xmpTag: UInt16 = 700

    /// The raw file's XMP packet; nil when it has none. Throws when the file isn't TIFF-based
    /// (CR3, RAF, ORF, RW2, …).
    static func packet(in url: URL) throws -> Data? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let layout = try Layout(handle)
        guard let entry = layout.xmp, entry.type == 1 || entry.type == 7, entry.count > 4 else { return nil }
        try handle.seek(toOffset: UInt64(entry.value))
        guard let data = try handle.read(upToCount: Int(entry.count)), data.count == Int(entry.count) else {
            throw Failure.damaged
        }
        return data
    }

    /// Writes `packet` into a copy of the file, checks that ImageIO still reads the copy as
    /// the same image, and then puts the copy in the file's place.
    static func write(_ packet: Data, into url: URL) throws {
        // Ends in the photo's extension: ImageIO tells raw formats apart by it.
        let temporary = url.deletingLastPathComponent()
            .appending(path: ".batchclassify-\(UUID().uuidString)-\(url.lastPathComponent)")
        // A clone on APFS: instant, and no extra space until the copy changes.
        try FileManager.default.copyItem(at: url, to: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }

        let handle = try FileHandle(forUpdating: temporary)
        do {
            try write(wrapped(packet), with: handle)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        try check(temporary, against: url)
        // Keeps the original's creation date, permissions and Finder tags.
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }

    /// Embedded XMP comes in an `<?xpacket?>` wrapper, which ImageIO's serialization leaves out.
    private static func wrapped(_ packet: Data) -> Data {
        guard !String(decoding: packet.prefix(64), as: UTF8.self).contains("<?xpacket") else { return packet }
        return Data("<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n".utf8) + packet
            + Data("\n<?xpacket end=\"w\"?>".utf8)
    }

    private static func write(_ packet: Data, with handle: FileHandle) throws {
        let layout = try Layout(handle)
        var end = try handle.seekToEnd()

        // The previous packet sits at the very end (this tool appended it): reuse its place.
        if let entry = layout.xmp, entry.count > 4,
           UInt64(entry.value) + UInt64(entry.count) == end, entry.value > layout.ifd0 {
            end = UInt64(entry.value)
            try handle.truncate(atOffset: end)
        }
        if end % 2 == 1 {
            try handle.write(contentsOf: Data([0]))
            end += 1
        }
        guard end + UInt64(packet.count) < UInt64(UInt32.max) else { throw Failure.damaged }
        let offset = UInt32(end)
        try handle.write(contentsOf: packet)
        end += UInt64(packet.count)

        if let entry = layout.xmp {
            // Count and offset of the existing entry; its type (BYTE or UNDEFINED) stays.
            try handle.seek(toOffset: UInt64(entry.position + 4))
            try handle.write(contentsOf: layout.bytes(UInt32(packet.count)) + layout.bytes(offset))
        } else {
            // A new IFD0: the old entries as they are, plus the XMP one in tag order.
            if end % 2 == 1 {
                try handle.write(contentsOf: Data([0]))
                end += 1
            }
            var entries = layout.rawEntries
            let xmp = layout.bytes(xmpTag) + layout.bytes(UInt16(1)) + layout.bytes(UInt32(packet.count))
                + layout.bytes(offset)
            let index = layout.tags.firstIndex { $0 > xmpTag } ?? entries.count
            entries.insert(xmp, at: index)
            var ifd = layout.bytes(UInt16(entries.count))
            for entry in entries { ifd += entry }
            ifd += layout.bytes(layout.next)
            guard end + UInt64(ifd.count) < UInt64(UInt32.max) else { throw Failure.damaged }
            try handle.write(contentsOf: ifd)
            try handle.seek(toOffset: 4)
            try handle.write(contentsOf: layout.bytes(UInt32(end)))
        }
    }

    /// The written copy must still read as the same image(s), with the new packet.
    private static func check(_ copy: URL, against original: URL) throws {
        guard let before = CGImageSourceCreateWithURL(original as CFURL, nil),
              let after = CGImageSourceCreateWithURL(copy as CFURL, nil),
              CGImageSourceGetStatus(after) == .statusComplete,
              CGImageSourceGetCount(after) == CGImageSourceGetCount(before),
              CGImageSourceGetType(after) == CGImageSourceGetType(before)
        else { throw Failure.damaged }
        let keys = [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyOrientation]
        let old = CGImageSourceCopyPropertiesAtIndex(before, 0, nil) as? [CFString: Any] ?? [:]
        let new = CGImageSourceCopyPropertiesAtIndex(after, 0, nil) as? [CFString: Any] ?? [:]
        for key in keys where (old[key] as? Int) != (new[key] as? Int) { throw Failure.damaged }
        guard CGImageSourceCopyMetadataAtIndex(after, 0, nil) != nil else { throw Failure.damaged }
    }

    /// The TIFF header and IFD0.
    private struct Layout {
        struct Entry {
            var tag: UInt16
            var type: UInt16
            var count: UInt32
            var value: UInt32
            /// Where the entry starts in the file.
            var position: Int
        }

        var bigEndian: Bool
        var ifd0: UInt32
        var tags: [UInt16] = []
        var rawEntries: [Data] = []
        var next: UInt32 = 0
        var xmp: Entry?

        init(_ handle: FileHandle) throws {
            try handle.seek(toOffset: 0)
            guard let header = try handle.read(upToCount: 8), header.count == 8 else { throw Failure.notTIFF }
            switch (header[0], header[1]) {
            case (0x49, 0x49): bigEndian = false
            case (0x4D, 0x4D): bigEndian = true
            default: throw Failure.notTIFF
            }
            ifd0 = 0
            // 42: plain TIFF. ORF ("RO"/"RS") and RW2 (0x55) have their own magic numbers.
            guard Self.uint16(header, at: 2, bigEndian) == 42 else { throw Failure.notTIFF }
            ifd0 = Self.uint32(header, at: 4, bigEndian)
            guard ifd0 >= 8, ifd0 % 2 == 0 else { throw Failure.damaged }

            try handle.seek(toOffset: UInt64(ifd0))
            guard let countBytes = try handle.read(upToCount: 2), countBytes.count == 2 else { throw Failure.damaged }
            let count = Int(Self.uint16(countBytes, at: 0, bigEndian))
            guard count > 0, count < 1000,
                  let body = try handle.read(upToCount: count * 12 + 4), body.count == count * 12 + 4
            else { throw Failure.damaged }
            for index in 0..<count {
                let start = index * 12
                let raw = Data(body[body.startIndex + start ..< body.startIndex + start + 12])
                let tag = Self.uint16(raw, at: 0, bigEndian)
                tags.append(tag)
                rawEntries.append(raw)
                if tag == RawXMP.xmpTag {
                    xmp = Entry(tag: tag, type: Self.uint16(raw, at: 2, bigEndian),
                                count: Self.uint32(raw, at: 4, bigEndian), value: Self.uint32(raw, at: 8, bigEndian),
                                position: Int(ifd0) + 2 + start)
                }
            }
            next = Self.uint32(body, at: count * 12, bigEndian)
        }

        func bytes(_ value: UInt16) -> Data {
            withUnsafeBytes(of: bigEndian ? value.bigEndian : value.littleEndian) { Data($0) }
        }

        func bytes(_ value: UInt32) -> Data {
            withUnsafeBytes(of: bigEndian ? value.bigEndian : value.littleEndian) { Data($0) }
        }

        private static func uint16(_ data: Data, at offset: Int, _ bigEndian: Bool) -> UInt16 {
            let a = UInt16(data[data.startIndex + offset]), b = UInt16(data[data.startIndex + offset + 1])
            return bigEndian ? a << 8 | b : b << 8 | a
        }

        private static func uint32(_ data: Data, at offset: Int, _ bigEndian: Bool) -> UInt32 {
            let bytes = (0..<4).map { UInt32(data[data.startIndex + offset + $0]) }
            return bigEndian
                ? bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3]
                : bytes[3] << 24 | bytes[2] << 16 | bytes[1] << 8 | bytes[0]
        }
    }
}
