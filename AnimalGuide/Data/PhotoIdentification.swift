import CoreGraphics
import Foundation

/// Turns BioCLIP's visual matches into a ranked list of species, weighted by where and when
/// the photo was taken.
///
/// Score of a species (log space, softmax at the end):
///   100 · cosine                         BioCLIP's own logit
/// + commonness · log(1 + observations)   commoner species are photographed more often
/// + location prior                       0 in its range at the point, log(0.3) in the
///                                        country but not the range, log(0.01) elsewhere
/// + nearby prior (online)                nearbyWeight · log(1 + n), n = verifiable iNaturalist
///                                        observations within 50 km in the photo's month ±1
///
/// The weights come from DataPipeline/bioclip/eval_accuracy.py on research-grade iNaturalist
/// photos; re-check them on a device with PhotoIdentificationSelfTest.
enum PhotoIdentification {
    struct Context: Sendable, Equatable {
        var point: GeoPoint?
        var date: Date?
    }

    struct Result: Identifiable, Sendable {
        let taxonID: Int
        let kingdom: Kingdom
        /// Share of the score among the listed candidates (0...1).
        let probability: Double
        let cosine: Float
        /// Whether its range map includes the point (nil without a point or a range map).
        let inRange: Bool?
        let inCountry: Bool?
        /// iNaturalist observations near the point around that time of year (nil offline).
        let nearbyObservations: Int?
        var id: Int { taxonID }
    }

    struct Weights: Sendable {
        var commonness: Float = 0.5
        var outsideRange: Float = log(0.3)
        var outsideCountry: Float = log(0.01)
        var nearby: Float = 0.5
        /// Visual candidates per kingdom considered for re-ranking.
        var candidates = 150
    }

    @MainActor static var weights = Weights()

    /// Whether the suggestions are worth showing as such. Photos without an animal or plant
    /// (a car, a landscape, a blurry shot) still get a ranked list; they show up as a weak
    /// best cosine *and* a flat list. Measured on a device (iNaturalist photos vs. other
    /// photos): this hides most non-animal photos and none of the right answers.
    static func isClearMatch(_ results: [Result]) -> Bool {
        guard let top = results.first else { return false }
        let bestCosine = results.map(\.cosine).max() ?? 0
        return bestCosine >= clearCosine || top.probability >= clearProbability
    }

    static let clearCosine: Float = 0.79
    static let clearProbability = 0.3

    /// Identifies the species in a photo. `libraries` are the catalogs to search (animals,
    /// plants); each must be loaded. Returns the best `limit` species, best first.
    @MainActor
    static func identify(_ image: CGImage, context: Context, libraries: [AnimalLibrary],
                         limit: Int = 10) async throws -> [Result] {
        let weights = weights
        let embedding = try await SpeciesClassifier.shared.embedding(of: image)
        let kingdoms = libraries.map { $0.kingdom }
        let matches = try await SpeciesClassifier.shared.visualMatches(
            for: embedding, kingdoms: kingdoms, limit: weights.candidates)
        guard !matches.isEmpty else { return [] }

        // Location: range maps at the point, and the countries each species lives in.
        var inRange: [Int: Bool] = [:]
        var inCountry: [Int: Bool] = [:]
        // Domestic animals: captive observations aren't verifiable, see the nearby prior.
        var domestic: Set<Int> = []
        for library in libraries {
            domestic.formUnion((try? await library.database?.domesticTaxa()) ?? [])
        }
        if let point = context.point {
            async let place = LocationLookup.place(at: point)
            for library in libraries {
                let ids = matches.filter { $0.kingdom == library.kingdom }.map { $0.taxonID }
                guard !ids.isEmpty else { continue }
                let mapped = try await library.database?.taxaWithRangeMaps() ?? []
                let here = try await library.taxa(at: point, among: Set(ids), tolerance: 0.3)
                for id in ids where mapped.contains(id) { inRange[id] = here.contains(id) }
                if let country = await place?.countryCode?.uppercased() {
                    let countries = try await library.rangeCountries(for: ids)
                    for id in ids { inCountry[id] = countries[id]?.contains(country) ?? false }
                }
            }
        }

        func offlineScore(_ match: VisualMatch) -> Float {
            var score = SpeciesClassifier.logitScale * match.cosine
            score += weights.commonness * log1p(Float(match.observations))
            if context.point != nil {
                switch (inRange[match.taxonID], inCountry[match.taxonID]) {
                case (true, _), (nil, true), (nil, nil): break     // in range, or nothing against it
                case (false, true), (false, nil): score += weights.outsideRange
                case (_, false): score += weights.outsideCountry
                }
            }
            return score
        }

        var scored = matches.map { ($0, offlineScore($0)) }.sorted { $0.1 > $1.1 }
        // Online: how often each of the leading candidates was observed near the point at
        // that time of year. Skipped offline or without a place.
        var nearby: [Int: Int]?
        if let point = context.point {
            let leading = scored.prefix(60).map { $0.0.taxonID }
            nearby = await NearbyObservations.counts(for: leading, near: point, around: context.date)
            if let nearby {
                // Captive animals aren't verifiable on iNaturalist, so domestic ones get the
                // best count among the candidates: pets and livestock live wherever people are.
                let busiest = leading.filter { !domestic.contains($0) }.map { nearby[$0] ?? 0 }.max() ?? 0
                scored = scored.map { item -> (VisualMatch, Float) in
                    guard leading.contains(item.0.taxonID) else { return item }
                    let count = domestic.contains(item.0.taxonID) ? busiest : nearby[item.0.taxonID] ?? 0
                    return (item.0, item.1 + weights.nearby * log1p(Float(count)))
                }.sorted { $0.1 > $1.1 }
            }
        }

        let top = Array(scored.prefix(max(limit, 30)))
        let maxScore = top.first?.1 ?? 0
        let exps = top.map { Double(exp($0.1 - maxScore)) }
        let total = exps.reduce(0, +)
        return zip(top, exps).prefix(limit).map { item, e in
            let (match, _) = item
            return Result(taxonID: match.taxonID, kingdom: match.kingdom, probability: e / total,
                          cosine: match.cosine, inRange: inRange[match.taxonID],
                          inCountry: inCountry[match.taxonID],
                          nearbyObservations: domestic.contains(match.taxonID)
                              ? nil : nearby.map { $0[match.taxonID] ?? 0 })
        }
    }
}

/// Verifiable iNaturalist observations of given taxa near a point, optionally limited to the
/// month of a date and the months before and after (seasonal species, migrants, flowering).
enum NearbyObservations {
    static func counts(for taxonIDs: [Int], near point: GeoPoint, around date: Date?,
                       radiusKilometers: Int = 50) async -> [Int: Int]? {
        guard !taxonIDs.isEmpty else { return [:] }
        var components = URLComponents(string: "https://api.inaturalist.org/v1/observations/species_counts")!
        var items = [
            URLQueryItem(name: "taxon_id", value: taxonIDs.map(String.init).joined(separator: ",")),
            URLQueryItem(name: "lat", value: String(format: "%.4f", point.latitude)),
            URLQueryItem(name: "lng", value: String(format: "%.4f", point.longitude)),
            URLQueryItem(name: "radius", value: String(radiusKilometers)),
            URLQueryItem(name: "verifiable", value: "true"),
            URLQueryItem(name: "per_page", value: "200"),
        ]
        if let date {
            let month = Calendar.current.component(.month, from: date)
            let months = [(month + 10) % 12 + 1, month, month % 12 + 1]
            items.append(URLQueryItem(name: "month", value: months.map(String.init).joined(separator: ",")))
        }
        components.queryItems = items
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("AnimalGuide", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return Dictionary(decoded.results.map { ($0.taxon.id, $0.count) }, uniquingKeysWith: +)
    }

    private struct Response: Decodable {
        struct Row: Decodable {
            struct Taxon: Decodable { let id: Int }
            let count: Int
            let taxon: Taxon
        }
        let results: [Row]
    }
}
