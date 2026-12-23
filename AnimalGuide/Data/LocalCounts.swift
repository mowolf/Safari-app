import Foundation

/// How often each species was observed around a place, bundled for photo identification
/// without a connection. The world is a quadtree of 4° to 0.5° cells, each with its own list of
/// species; only the cell at the point is read. Written by `DataPipeline/local_counts.py`, which
/// describes the format.
actor LocalCounts {
    static let shared = LocalCounts(url: Bundle.main.url(forResource: "LocalCounts", withExtension: "bin"))

    private let url: URL?
    private var file: File?
    private var didOpen = false

    init(url: URL?) {
        self.url = url
    }

    /// Observations by taxon in the cell around a point; nil where nothing was recorded.
    func counts(at point: GeoPoint) -> [Int: Int]? {
        if !didOpen {
            didOpen = true
            file = url.flatMap { try? Data(contentsOf: $0, options: .alwaysMapped) }.flatMap(File.init)
        }
        return file?.counts(at: point)
    }

    private struct File {
        private static let levels = 4
        private static let countStep = 0.65

        private let data: Data
        private let speciesCount: Int
        private let cellCount: Int

        init?(_ data: Data) {
            guard data.count > 16, data.prefix(4).elementsEqual("ACNT".utf8) else { return nil }
            self.data = data
            speciesCount = Self.word(data, at: 8)
            cellCount = Self.word(data, at: 12)
            guard Self.word(data, at: 4) == 1, speciesCount > 0, cellCount > 0,
                  data.count > 16 + 4 * (speciesCount + 2 * cellCount + 1) else { return nil }
        }

        func counts(at point: GeoPoint) -> [Int: Int]? {
            for level in 0..<Self.levels {
                let perDegree = Double(1 << level) / 4
                let row = min(max(Int((point.latitude + 90) * perDegree), 0), Int(180 * perDegree) - 1)
                let column = min(max(Int((point.longitude + 180) * perDegree), 0), Int(360 * perDegree) - 1)
                if let cell = index(of: level << 20 | row << 10 | column) { return species(inCell: cell) }
            }
            return nil
        }

        /// Binary search in the sorted cell keys.
        private func index(of key: Int) -> Int? {
            var low = 0, high = cellCount
            while low < high {
                let middle = (low + high) / 2
                if word(speciesCount + middle) < key { low = middle + 1 } else { high = middle }
            }
            return low < cellCount && word(speciesCount + low) == key ? low : nil
        }

        private func species(inCell cell: Int) -> [Int: Int]? {
            let offsets = speciesCount + cellCount
            let start = 16 + 4 * (offsets + cellCount + 1)
            let range = (start + word(offsets + cell))..<(start + word(offsets + cell + 1))
            guard range.upperBound <= data.count,
                  let raw = try? (Data(data[range]) as NSData).decompressed(using: .zlib) as Data else { return nil }
            let bytes = [UInt8](raw)
            var position = 0

            func next() -> Int? {
                var value = 0, shift = 0
                while position < bytes.count, shift < 35 {
                    let byte = Int(bytes[position])
                    position += 1
                    value |= (byte & 127) << shift
                    if byte < 128 { return value }
                    shift += 7
                }
                return nil
            }

            guard let count = next(), count <= speciesCount else { return nil }
            var taxa: [Int] = []
            taxa.reserveCapacity(count)
            var index = -1
            for _ in 0..<count {
                guard let gap = next() else { return nil }
                index += gap + 1
                guard index < speciesCount else { return nil }
                taxa.append(word(index))
            }
            guard position + (count + 1) / 2 <= bytes.count else { return nil }
            var result = [Int: Int](minimumCapacity: count)
            for (offset, taxon) in taxa.enumerated() {
                let code = Int(bytes[position + offset / 2] >> (offset.isMultiple(of: 2) ? 0 : 4)) & 15
                result[taxon] = Int((2 * pow(2, Self.countStep * Double(code))).rounded())
            }
            return result
        }

        /// The n-th 32-bit number after the header.
        private func word(_ n: Int) -> Int { Self.word(data, at: 16 + 4 * n) }

        private static func word(_ data: Data, at offset: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
    }
}
