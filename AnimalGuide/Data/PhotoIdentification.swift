import CoreGraphics
import Foundation

/// Turns BioCLIP's visual matches into a ranked list of species, weighted by where and when
/// the photo was taken.
///
/// Score of a species (log space, softmax at the end):
///   100 · cosine                         BioCLIP's own logit
/// + commonness · log(1 + n)              n = iNaturalist observations in the photo's country
///                                        (worldwide without a place): locally common species
///                                        are photographed more often. Little or nothing once
///                                        closer counts are known.
/// + location prior                       0 in its range at the point, log(0.3) in the
///                                        country but not the range, log(0.01) elsewhere
/// + local prior                          local · log(1 + n), n = observations in the bundled
///                                        50-400 km cell around the point (LocalCounts)
/// + nearby prior (online)                nearby · log(1 + n), n = verifiable iNaturalist
///                                        observations within 50 km in the photo's month ±1
///                                        With both, each counts half.
///
/// The weights come from research-grade iNaturalist photos (DataPipeline/bioclip/
/// eval_context.py; results in DataPipeline/README.md). The time of day and the months a
/// species is seen were measured too and don't help: look-alikes are mostly relatives with the
/// same habits. Re-check on a device with PhotoIdentificationSelfTest.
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
        /// For worldwide observations, when the country isn't known.
        var worldwide: Float = 0.5
        /// For observations in the photo's country: alone, and with only the nearby prior.
        var country: Float = 0.4
        var countryWithNearby: Float = 0.1
        /// For the bundled counts around the point: alone, and together with `nearby`.
        var local: Float = 1
        var localWithNearby: Float = 0.5
        var outsideRange: Float = log(0.3)
        var outsideCountry: Float = log(0.01)
        var nearby: Float = 1
        var nearbyWithLocal: Float = 0.5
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
    static let clearProbability = 0.35

    /// What is known about a candidate besides its looks.
    struct Evidence: Sendable {
        var cosine: Float
        var worldwide = 0
        /// Observations in the photo's country (0 if it doesn't live there); nil without a country.
        var inCountry: Int?
        var livesInCountry: Bool?
        var inRange: Bool?
        /// Observations in the bundled cell around the point; nil where it has none of the candidates.
        var local: Int?
        /// Observations near the point; nil offline.
        var nearby: Int?
    }

    static func score(_ evidence: Evidence, weights: Weights) -> Float {
        var score = SpeciesClassifier.logitScale * evidence.cosine
        if let local = evidence.local {
            // The cell says it all: the country's or the world's counts add nothing to it.
            score += (evidence.nearby == nil ? weights.local : weights.localWithNearby) * log1p(Float(local))
        } else if let count = evidence.inCountry {
            score += (evidence.nearby == nil ? weights.country : weights.countryWithNearby) * log1p(Float(count))
        } else {
            score += weights.worldwide * log1p(Float(evidence.worldwide))
        }
        switch (evidence.inRange, evidence.livesInCountry) {
        case (true, _), (nil, true), (nil, nil): break     // in range, or nothing against it
        case (false, true), (false, nil): score += weights.outsideRange
        case (_, false): score += weights.outsideCountry
        }
        if let nearby = evidence.nearby {
            score += (evidence.local == nil ? weights.nearby : weights.nearbyWithLocal) * log1p(Float(nearby))
        }
        return score
    }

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
        var countryCounts: [Int: Int]?
        // Domestic animals: captive observations aren't verifiable, see the nearby prior.
        var domestic: Set<Int> = []
        for library in libraries {
            domestic.formUnion((try? await library.database?.domesticTaxa()) ?? [])
        }
        if let point = context.point {
            var country = await CountryShapes.shared.code(at: point)
            if country == nil { country = await LocationLookup.place(at: point)?.countryCode?.uppercased() }
            for library in libraries {
                let ids = matches.filter { $0.kingdom == library.kingdom }.map { $0.taxonID }
                guard !ids.isEmpty else { continue }
                let mapped = try await library.database?.taxaWithRangeMaps() ?? []
                let here = try await library.taxa(at: point, among: Set(ids), tolerance: 0.3)
                for id in ids where mapped.contains(id) { inRange[id] = here.contains(id) }
                if let country {
                    let counts = try await library.observations(of: ids, inCountry: country)
                    for id in ids { inCountry[id] = counts[id] != nil }
                    countryCounts = (countryCounts ?? [:]).merging(counts) { max($0, $1) }
                }
            }
        }

        // A place the catalog has no list for (a few territories): only the worldwide counts are left.
        if countryCounts?.isEmpty == true {
            countryCounts = nil
            inCountry = [:]
        }

        var evidence = matches.map { match in
            Evidence(cosine: match.cosine, worldwide: match.observations,
                     inCountry: countryCounts.map { $0[match.taxonID] ?? 0 },
                     livesInCountry: inCountry[match.taxonID], inRange: inRange[match.taxonID])
        }
        // Captive animals aren't verifiable on iNaturalist, so domestic ones get the best count
        // among the leading candidates: pets and livestock live wherever people are.
        func ranking() -> [Int] {
            let scores = evidence.map { score($0, weights: weights) }
            return matches.indices.sorted { scores[$0] > scores[$1] }
        }
        func shareBusiest(_ count: WritableKeyPath<Evidence, Int?>, among leading: some Sequence<Int>) {
            let busiest = leading.filter { !domestic.contains(matches[$0].taxonID) }
                .compactMap { evidence[$0][keyPath: count] }.max() ?? 0
            for index in matches.indices where domestic.contains(matches[index].taxonID) {
                if evidence[index][keyPath: count] != nil { evidence[index][keyPath: count] = busiest }
            }
        }
        if countryCounts != nil { shareBusiest(\.inCountry, among: ranking().prefix(60)) }

        // The bundled counts around the point, unless it has none of the candidates (open sea,
        // places without observers): the country says more then.
        if let point = context.point, let local = await LocalCounts.shared.counts(at: point),
           matches.contains(where: { local[$0.taxonID] != nil }) {
            let leading = Array(ranking().prefix(60))
            for index in matches.indices { evidence[index].local = local[matches[index].taxonID] ?? 0 }
            shareBusiest(\.local, among: leading)
        }

        // Online: how often each of the leading candidates was observed near the point at
        // that time of year. Skipped offline or without a place, and where nobody has
        // recorded any of them.
        var nearby: [Int: Int]?
        if let point = context.point {
            let leading = Array(ranking().prefix(60))
            nearby = await NearbyObservations.counts(for: leading.map { matches[$0].taxonID }, near: point,
                                                     around: context.date)
            if let nearby, nearby.values.contains(where: { $0 > 0 }) {
                // The others weren't looked up; without a count they would skip the prior's scale.
                for index in matches.indices { evidence[index].nearby = 0 }
                for index in leading { evidence[index].nearby = nearby[matches[index].taxonID] ?? 0 }
                shareBusiest(\.nearby, among: leading)
            }
        }
        let scored = ranking().map { (matches[$0], score(evidence[$0], weights: weights)) }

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
