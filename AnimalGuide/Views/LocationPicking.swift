import SwiftUI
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
    nonisolated static func place(at point: GeoPoint) async -> Place? {
        let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first else { return nil }
        let address = item.addressRepresentations
        return Place(countryCode: address?.region?.identifier, name: address?.cityName)
    }
}

/// Full-screen map with a fixed pin in the middle: pan the map to place it.
struct MapLocationPicker: View {
    @Binding var point: GeoPoint?

    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition
    @State private var center: GeoPoint?
    @AppStorage("mapPickerSatellite") private var isSatellite = false

    init(point: Binding<GeoPoint?>) {
        _point = point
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
            centerPin.allowsHitTesting(false)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let center {
                    Text(center.formatted)
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: .capsule)
                }
                Button {
                    point = center
                    dismiss()
                } label: {
                    Text("Use This Location")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .disabled(center == nil)
            }
            .padding()
        }
        .navigationTitle("Choose on Map")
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
