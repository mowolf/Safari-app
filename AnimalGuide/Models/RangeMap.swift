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

        /// Relative size on the globe (holes not subtracted).
        var area: Double {
            guard let ring = rings.first, let last = ring.last else { return 0 }
            var sum = 0.0
            var previous = last
            for point in ring {
                // Longitude and the sine of latitude: an equal-area projection.
                sum += previous.longitude * sin(point.latitude * .pi / 180)
                    - point.longitude * sin(previous.latitude * .pi / 180)
                previous = point
            }
            return abs(sum) / 2
        }
    }

    let taxonID: Int
    let polygons: [Polygon]
    let minLatitude: Double
    let minLongitude: Double
    let maxLatitude: Double
    let maxLongitude: Double
    /// Where the map comes from when not the iNaturalist geomodel (`range_source`): "gard"
    /// for the GARD reptile maps (`DataPipeline/gard_ranges.py`).
    var source: String?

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
        guard let inflated = try? (deflated as NSData).decompressed(using: .zlib) as Data else {
            throw DecodingError.decompressionFailed
        }
        try self.init(taxonID: taxonID, encoded: [UInt8](inflated), quantum: quantum, bounds: bounds)
    }
}

extension [RangeMap.Polygon] {
    /// The largest polygons that together make up 99 % of the area.
    var mainPart: [RangeMap.Polygon] {
        let sized = map { (polygon: $0, area: $0.area) }.sorted { $0.area > $1.area }
        let target = sized.reduce(0) { $0 + $1.area } * 0.99
        var covered = 0.0
        var main: [RangeMap.Polygon] = []
        for (polygon, area) in sized {
            if covered >= target && !main.isEmpty { break }
            main.append(polygon)
            covered += area
        }
        return main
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

extension RangeMap {
    /// Whether the range includes a point, or passes within `tolerance` degrees of it.
    /// The tolerance makes up for the simplified shapes, whose edges can be
    /// off by a few kilometres.
    func contains(latitude: Double, longitude: Double, tolerance: Double = 0) -> Bool {
        guard latitude >= minLatitude - tolerance, latitude <= maxLatitude + tolerance,
              longitude >= minLongitude - tolerance, longitude <= maxLongitude + tolerance else { return false }

        // Even-odd rule per polygon: holes (further rings) flip the result back.
        for polygon in polygons {
            var inside = false
            for ring in polygon.rings where ring.count > 2 {
                var previous = ring[ring.count - 1]
                for point in ring {
                    if (point.latitude > latitude) != (previous.latitude > latitude) {
                        let crossing = (previous.longitude - point.longitude) * (latitude - point.latitude)
                            / (previous.latitude - point.latitude) + point.longitude
                        if longitude < crossing { inside.toggle() }
                    }
                    previous = point
                }
            }
            if inside { return true }
        }
        guard tolerance > 0 else { return false }

        // Near an edge? Distances in degrees, longitude scaled to the latitude.
        let scale = max(cos(latitude * .pi / 180), 0.01)
        let limit = tolerance * tolerance
        for polygon in polygons {
            for ring in polygon.rings where ring.count > 1 {
                var previous = ring[ring.count - 1]
                for point in ring {
                    let ax = (previous.longitude - longitude) * scale, ay = previous.latitude - latitude
                    let bx = (point.longitude - longitude) * scale, by = point.latitude - latitude
                    let dx = bx - ax, dy = by - ay
                    let length = dx * dx + dy * dy
                    let t = length > 0 ? min(max(-(ax * dx + ay * dy) / length, 0), 1) : 0
                    let cx = ax + t * dx, cy = ay + t * dy
                    if cx * cx + cy * cy <= limit { return true }
                    previous = point
                }
            }
        }
        return false
    }
}
