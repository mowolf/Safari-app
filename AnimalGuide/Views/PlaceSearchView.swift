import SwiftUI
import MapKit

/// A place picked from a search or from earlier sightings.
struct PickedPlace: Hashable {
    var point: GeoPoint?
    var name: String?
    var countryCode: String?

    /// "Shanghai, 🇨🇳 China", "Masai Mara" or the coordinates.
    var title: String {
        let country = countryCode.map { code in
            "\(Region.flag(forISOCode: code) ?? "") \(Locale.current.localizedString(forRegionCode: code) ?? code)"
                .trimmingCharacters(in: .whitespaces)
        }
        switch (name, country) {
        case let (name?, country?): return "\(name), \(country)"
        case let (name?, nil): return name
        case let (nil, country?): return country
        default: return point?.formatted ?? String(localized: "Unknown location")
        }
    }
}

/// A search hit with a short address under it.
struct PlaceSearchResult: Identifiable {
    let id = UUID()
    let place: PickedPlace
    let subtitle: String?
}

enum PlaceSearch {
    /// Towns, addresses and points of interest matching `text`, via Apple Maps.
    static func results(for text: String) async -> [PlaceSearchResult] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = [.address, .pointOfInterest]
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems.map { item in
            let address = item.addressRepresentations
            let code = address?.region?.identifier
            return PlaceSearchResult(place: PickedPlace(point: GeoPoint(item.location.coordinate),
                                                        name: item.name ?? address?.cityName,
                                                        countryCode: code?.count == 2 ? code?.uppercased() : nil),
                                     subtitle: item.address?.shortAddress)
        }
    }

    /// Distinct places of earlier sightings with a position, most recent first. Positions
    /// within about 100 m with the same name count as one place.
    static func previousPlaces(in sightings: [Sighting], limit: Int = 30) -> [PickedPlace] {
        var seen = Set<String>()
        var places: [PickedPlace] = []
        for sighting in sightings {
            guard let point = sighting.point else { continue }
            let name = sighting.location?.trimmingCharacters(in: .whitespacesAndNewlines)
            let place = PickedPlace(point: point,
                                    name: name?.isEmpty == false ? name : nil,
                                    countryCode: sighting.countryCode)
            let key = "\(place.name ?? "")|\(place.countryCode ?? "")|"
                + "\((point.latitude * 1000).rounded()),\((point.longitude * 1000).rounded())"
            if seen.insert(key).inserted {
                places.append(place)
                if places.count == limit { break }
            }
        }
        return places
    }
}

/// A place in a list: name and country, with a grey line below.
struct PlaceRow: View {
    let place: PickedPlace
    let subtitle: String?
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.title)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
        }
    }
}
