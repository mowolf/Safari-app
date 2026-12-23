import Foundation

/// The country at a point from bundled outlines (`DataPipeline/country_shapes.py`), so it is
/// known without a connection; Apple's reverse geocoding needs one.
actor CountryShapes {
    static let shared = CountryShapes()

    private struct File: Decodable {
        struct Country: Decodable {
            let code: String
            /// West, south, east, north.
            let bounds: [Double]
            let shape: Data
        }
        let quantum: Double
        let countries: [Country]
    }

    private var file: File?
    private var decoded: [String: RangeMap] = [:]

    /// The ISO code of the country at a point, or of one within about 30 km (coasts, islets).
    func code(at point: GeoPoint) -> String? {
        if file == nil, let url = Bundle.main.url(forResource: "CountryShapes", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            file = try? JSONDecoder().decode(File.self, from: data)
        }
        guard let file else { return nil }
        for tolerance in [0, 0.1, 0.3] {
            for country in file.countries where country.bounds.count == 4 {
                let bounds = country.bounds
                // Longitude degrees shrink towards the poles; `contains` checks the distance.
                guard point.latitude >= bounds[1] - tolerance, point.latitude <= bounds[3] + tolerance,
                      point.longitude >= bounds[0] - tolerance, point.longitude <= bounds[2] + tolerance,
                      let shape = shape(of: country, quantum: file.quantum) else { continue }
                if shape.contains(latitude: point.latitude, longitude: point.longitude, tolerance: tolerance) {
                    return country.code
                }
            }
        }
        return nil
    }

    private func shape(of country: File.Country, quantum: Double) -> RangeMap? {
        if let known = decoded[country.code] { return known }
        let b = country.bounds
        let shape = try? RangeMap(taxonID: 0, deflated: country.shape, quantum: quantum,
                                  bounds: (minLon: b[0], minLat: b[1], maxLon: b[2], maxLat: b[3]))
        decoded[country.code] = shape
        return shape
    }
}
