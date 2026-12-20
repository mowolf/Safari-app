import SwiftUI
import SwiftData
import MapKit
import CoreLocation

/// A position on Earth (WGS 84). Plain values, so it is Sendable and Hashable.
struct GeoPoint: Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// "1.40612° S, 35.01234° E"
    var formatted: String {
        func part(_ value: Double, _ positive: String, _ negative: String) -> String {
            "\(abs(value).formatted(.number.precision(.fractionLength(5))))° \(value >= 0 ? positive : negative)"
        }
        return "\(part(latitude, "N", "S")), \(part(longitude, "E", "W"))"
    }
}

/// A place with the animals whose range map includes it.
struct LocationMatch: Hashable, Sendable {
    let point: GeoPoint
    var name: String?
    /// Range maps that include the point (within the lookup's tolerance).
    let taxonIDs: Set<Int>
    /// The candidates that have a range map at all: the others might live at the point.
    var mappedTaxonIDs: Set<Int> = []

    var title: String { name ?? point.formatted }

    // The ids follow from the point, so the point identifies the location.
    static func == (lhs: LocationMatch, rhs: LocationMatch) -> Bool {
        lhs.point == rhs.point && lhs.name == rhs.name
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(point)
    }
}

extension Sighting {
    var point: GeoPoint? {
        guard let latitude, let longitude else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }
}

enum LocationLookup {
    enum Failure: LocalizedError {
        case denied, unavailable

        var errorDescription: String? {
            switch self {
            case .denied: String(localized: "Location access is turned off. Allow it for Animal Guide in Settings.")
            case .unavailable: String(localized: "Could not determine your location.")
            }
        }
    }

    /// The device's current position. Asks for permission the first time.
    nonisolated static func currentPosition(timeout: Duration = .seconds(20)) async throws -> GeoPoint {
        try await withThrowingTaskGroup(of: GeoPoint.self) { group in
            group.addTask {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                        throw Failure.denied
                    }
                    if let location = update.location {
                        return GeoPoint(location.coordinate)
                    }
                }
                throw Failure.unavailable
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw Failure.unavailable
            }
            defer { group.cancelAll() }
            guard let point = try await group.next() else { throw Failure.unavailable }
            return point
        }
    }

    struct Place: Sendable {
        var countryCode: String?
        var name: String?
    }

    /// Country and town at a position, via Apple's reverse geocoder.
    /// Apple's reverse geocoding can hang instead of failing when it throttles (many
    /// lookups in a row), so this gives up after `timeout`.
    nonisolated static func place(at point: GeoPoint, timeout: Duration = .seconds(6)) async -> Place? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let lookup = Task { once.resume(await reverseGeocode(point)) }
            Task {
                try? await Task.sleep(for: timeout)
                lookup.cancel()
                once.resume(nil)
            }
        }
    }

    private nonisolated static func reverseGeocode(_ point: GeoPoint) async -> Place? {
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first else { return nil }
        let address = item.addressRepresentations
        return Place(countryCode: address?.region?.identifier, name: address?.cityName)
    }
}

/// Full-screen map with a fixed pin in the middle: pan the map, or search for a place by
/// name, to place it. Search results and earlier sightings' places move the map there and
/// show a marker, so the place can be checked before using it.
struct MapLocationPicker: View {
    @Binding var point: GeoPoint?
    /// Called instead of setting `point` when the pin is still on a found place, with its
    /// name and country.
    var onPickPlace: ((PickedPlace) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Sighting.createdAt, order: .reverse) private var sightings: [Sighting]
    @State private var position: MapCameraPosition
    @State private var center: GeoPoint?
    @State private var query = ""
    @State private var isSearchPresented = false
    @State private var results: [PlaceSearchResult] = []
    @State private var isSearching = false
    /// The place last chosen from the search or the earlier places.
    @State private var foundPlace: PickedPlace?
    @AppStorage("mapPickerSatellite") private var isSatellite = false

    init(point: Binding<GeoPoint?>, onPickPlace: ((PickedPlace) -> Void)? = nil) {
        _point = point
        self.onPickPlace = onPickPlace
        if let current = point.wrappedValue {
            _position = State(initialValue: .region(MKCoordinateRegion(center: current.coordinate,
                                                                       latitudinalMeters: 4000,
                                                                       longitudinalMeters: 4000)))
            _center = State(initialValue: current)
        } else {
            _position = State(initialValue: .userLocation(fallback: .automatic))
        }
    }

    var body: some View {
        Map(position: $position) {
            UserAnnotation()
            if let foundPlace, let found = foundPlace.point {
                Marker(foundPlace.name ?? foundPlace.title, systemImage: "mappin", coordinate: found.coordinate)
                    .tint(.red)
            }
        }
        .mapStyle(isSatellite ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .continuous) { context in
            center = GeoPoint(context.region.center)
        }
        .overlay {
            // The found place's marker stands in for the pin while the map is on it.
            if placeAtCenter == nil {
                centerPin.allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let center {
                    Group {
                        if let placeAtCenter {
                            Text(placeAtCenter.title)
                                .font(.caption.weight(.semibold))
                        } else {
                            Text(center.formatted)
                                .font(.caption.monospacedDigit())
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: .capsule)
                }
                Button(action: useLocation) {
                    Text("Use This Location")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .frame(maxWidth: 520)
                .disabled(center == nil)
            }
            .padding()
        }
        .searchable(text: $query, isPresented: $isSearchPresented,
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text("City, park or region"))
        .searchSuggestions { suggestions }
        .task(id: trimmedQuery) { await search(trimmedQuery) }
        .navigationTitle("Select Place")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(isSatellite ? "Map" : "Satellite",
                       systemImage: isSatellite ? "map" : "globe.europe.africa.fill") {
                    isSatellite.toggle()
                }
            }
        }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder
    private var suggestions: some View {
        if trimmedQuery.isEmpty {
            let previous = PlaceSearch.previousPlaces(in: sightings)
            if !previous.isEmpty {
                Section("Previous Places") {
                    ForEach(previous, id: \.self) { place in
                        suggestion(place, subtitle: nil, systemImage: "clock.arrow.circlepath")
                    }
                }
            }
        } else if isSearching, results.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else if results.isEmpty {
            Text("No places found.")
                .foregroundStyle(.secondary)
        } else {
            ForEach(results) { result in
                suggestion(result.place, subtitle: result.subtitle, systemImage: "mappin.circle.fill")
            }
        }
    }

    private func suggestion(_ place: PickedPlace, subtitle: String?, systemImage: String) -> some View {
        Button {
            show(place)
        } label: {
            PlaceRow(place: place, subtitle: subtitle, systemImage: systemImage)
        }
        .tint(.primary)
    }

    /// Moves the map to a found place and closes the search, so it can be checked on the map.
    private func show(_ place: PickedPlace) {
        guard let found = place.point else { return }
        foundPlace = place
        isSearchPresented = false
        withAnimation {
            position = .region(MKCoordinateRegion(center: found.coordinate,
                                                  latitudinalMeters: 8000,
                                                  longitudinalMeters: 8000))
        }
    }

    /// The found place while the map is still centered on it (within about 100 m).
    private var placeAtCenter: PickedPlace? {
        guard let foundPlace, let found = foundPlace.point, let center else { return nil }
        let distance = CLLocation(latitude: found.latitude, longitude: found.longitude)
            .distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude))
        return distance < 100 ? foundPlace : nil
    }

    private func useLocation() {
        if let place = placeAtCenter, let onPickPlace {
            onPickPlace(place)
        } else if let place = placeAtCenter {
            point = place.point
        } else {
            point = center
        }
        dismiss()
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
        let found = await PlaceSearch.results(for: text)
        guard !Task.isCancelled else { return }
        results = found
        isSearching = false
    }

    /// The pin's tip marks the map's center.
    private var centerPin: some View {
        ZStack {
            Circle()
                .fill(.black.opacity(0.25))
                .frame(width: 8, height: 4)
            Image(systemName: "mappin")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.red)
                .shadow(radius: 2, y: 1)
                .offset(y: -20)
        }
    }
}

/// Small non-interactive map showing a sighting's position.
struct SightingMapPreview: View {
    let point: GeoPoint

    var body: some View {
        Map(initialPosition: .region(MKCoordinateRegion(center: point.coordinate,
                                                        latitudinalMeters: 6000,
                                                        longitudinalMeters: 6000)),
            interactionModes: []) {
            Marker("", systemImage: "binoculars.fill", coordinate: point.coordinate)
                .tint(Color.seen)
        }
        .id(point) // recenter when the point changes
    }
}

/// Resumes a continuation with the first value only (a result racing a timeout).
private final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
