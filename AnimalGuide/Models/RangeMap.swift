import Foundation

/// A taxon's simplified iNaturalist Open Range Map, decoded from `AnimalRanges.sqlite`.
struct RangeMap: Sendable, Hashable {
    struct Coordinate: Sendable, Hashable {
        let latitude: Double
        let longitude: Double
    }

    /// A polygon: the first ring is the outer boundary, any further rings are holes.
    struct Polygon: Sendable, Hashable {
        let rings: [[Coordinate]]
    }

    let taxonID: Int
    let polygons: [Polygon]
    let minLatitude: Double
    let minLongitude: Double
    let maxLatitude: Double
    let maxLongitude: Double

    enum DecodingError: Error {
        case decompressionFailed
        case truncated
    }

    /// Decodes the encoding written by `encode_range()` in `DataPipeline/build_database.py`
    /// (after DEFLATE decompression): varint polygon count; per polygon a varint ring
    /// count; per ring a varint point count followed by zigzag varint deltas of
    /// (longitude, latitude) in `quantum` degree units. Deltas continue across rings.
    init(taxonID: Int, encoded bytes: [UInt8], quantum: Double,
         bounds: (minLon: Double, minLat: Double, maxLon: Double, maxLat: Double)) throws {
        var reader = VarintReader(bytes: bytes)
        var x = 0
        var y = 0
        var polygons: [Polygon] = []
        let polygonCount = try reader.next()
        polygons.reserveCapacity(polygonCount)
        for _ in 0..<polygonCount {
            let ringCount = try reader.next()
            var rings: [[Coordinate]] = []
            rings.reserveCapacity(ringCount)
            for _ in 0..<ringCount {
                let pointCount = try reader.next()
                var ring: [Coordinate] = []
                ring.reserveCapacity(pointCount)
                for _ in 0..<pointCount {
                    x += try reader.next()
                    y += try reader.next()
                    ring.append(Coordinate(latitude: Double(y) * quantum, longitude: Double(x) * quantum))
                }
                rings.append(ring)
            }
            polygons.append(Polygon(rings: rings))
        }
        self.taxonID = taxonID
        self.polygons = polygons
        self.minLongitude = bounds.minLon
        self.minLatitude = bounds.minLat
        self.maxLongitude = bounds.maxLon
        self.maxLatitude = bounds.maxLat
    }

    /// Decodes a raw-DEFLATE compressed shape as stored in the database.
    init(taxonID: Int, deflated: Data, quantum: Double,
         bounds: (minLon: Double, minLat: Double, maxLon: Double, maxLat: Double)) throws {
        #if canImport(Darwin)
        guard let inflated = try? (deflated as NSData).decompressed(using: .zlib) as Data else {
            throw DecodingError.decompressionFailed
        }
        try self.init(taxonID: taxonID, encoded: [UInt8](inflated), quantum: quantum, bounds: bounds)
        #else
        throw DecodingError.decompressionFailed
        #endif
    }
}

private struct VarintReader {
    let bytes: [UInt8]
    var index = 0

    /// Reads one zigzag-encoded varint (every value in the encoding is zigzagged).
    mutating func next() throws -> Int {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard index < bytes.count, shift < 64 else { throw RangeMap.DecodingError.truncated }
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { break }
            shift += 7
        }
        return Int(Int64(bitPattern: (result >> 1) ^ (0 &- (result & 1))))
    }
}
