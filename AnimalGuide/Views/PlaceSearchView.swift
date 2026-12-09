import SwiftUI
import SwiftData
import MapKit

/// A place picked from a search or from earlier sightings.
struct PickedPlace: Hashable {
    var point: GeoPoint?
    var name: String?
    var countryCode: String?
}

/// Finds a place by name ("Shanghai", "Masai Mara") with Apple Maps, and lists the places
/// of earlier sightings while the search is empty.
struct PlaceSearchView: View {
    var onPick: (PickedPlace) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Sighting.createdAt, order: .reverse) private var sightings: [Sighting]
    @State private var query = ""
    @State private var results: [Result] = []
    @State private var isSearching = false

    struct Result: Identifiable {
        let id = UUID()
        let place: PickedPlace
        let subtitle: String?
    }

    var body: some View {
        List {
            if trimmedQuery.isEmpty {
                if previousPlaces.isEmpty {
                    ContentUnavailableView("Search for a Place", systemImage: "magnifyingglass",
                                           description: Text("Type a city, park or region, e.g. Shanghai or Masai Mara."))
                } else {
                    Section("Previous Places") {
                        ForEach(previousPlaces, id: \.self) { place in
                            row(place, subtitle: place.point?.formatted, systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
            } else if results.isEmpty, !isSearching {
                ContentUnavailableView.search(text: trimmedQuery)
            } else {
                ForEach(results) { result in
                    row(result.place, subtitle: result.subtitle, systemImage: "mappin.circle.fill")
                }
            }
        }
        .overlay {
            if isSearching, results.isEmpty {
                ProgressView()
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text("City, park or region"))
        .navigationTitle("Search Places")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: trimmedQuery) { await search(trimmedQuery) }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func row(_ place: PickedPlace, subtitle: String?, systemImage: String) -> some View {
        Button {
            onPick(place)
            dismiss()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(of: place))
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
        // Rows read as places, not as tinted buttons.
        .tint(.primary)
    }

    private func title(of place: PickedPlace) -> String {
        let country = place.countryCode.map { code in
            "\(Region.flag(forISOCode: code) ?? "") \(Locale.current.localizedString(forRegionCode: code) ?? code)"
                .trimmingCharacters(in: .whitespaces)
        }
        switch (place.name, country) {
        case let (name?, country?): return "\(name), \(country)"
        case let (name?, nil): return name
        case let (nil, country?): return country
        default: return place.point?.formatted ?? String(localized: "Unknown location")
        }
    }

    /// Distinct places of earlier sightings, most recent first. Positions within about
    /// 100 m with the same name count as one place.
    private var previousPlaces: [PickedPlace] {
        var seen = Set<String>()
        var places: [PickedPlace] = []
        for sighting in sightings {
            let name = sighting.location?.trimmingCharacters(in: .whitespacesAndNewlines)
            let place = PickedPlace(point: sighting.point,
                                    name: name?.isEmpty == false ? name : nil,
                                    countryCode: sighting.countryCode)
            guard place.point != nil || place.name != nil else { continue }
            let key = [place.name ?? "",
                       place.countryCode ?? "",
                       place.point.map { "\(($0.latitude * 1000).rounded()),\(($0.longitude * 1000).rounded())" } ?? ""]
                .joined(separator: "|")
            if seen.insert(key).inserted {
                places.append(place)
            }
            if places.count == 30 { break }
        }
        return places
    }

    private func search(_ text: String) async {
        guard !text.isEmpty else {
            results = []
            isSearching = false
            return
        }
        isSearching = true
        // Wait for a pause in typing; a new keystroke cancels this task.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = [.address, .pointOfInterest]
        let response = try? await MKLocalSearch(request: request).start()
        guard !Task.isCancelled else { return }
        results = (response?.mapItems ?? []).map { item in
            let address = item.addressRepresentations
            let code = address?.region?.identifier
            return Result(place: PickedPlace(point: GeoPoint(item.location.coordinate),
                                             name: item.name ?? address?.cityName,
                                             countryCode: code?.count == 2 ? code?.uppercased() : nil),
                          subtitle: item.address?.shortAddress)
        }
        isSearching = false
    }
}
