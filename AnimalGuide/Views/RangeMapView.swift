import SwiftUI
import MapKit

/// Draws a taxon's range map as a single multi-polygon overlay on an MKMapView.
struct RangeMapView: UIViewRepresentable {
    let range: RangeMap
    let color: Color
    var isInteractive = false

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        mapView.pointOfInterestFilter = .excludingAll
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        mapView.showsCompass = isInteractive
        mapView.showsScale = isInteractive
        mapView.isUserInteractionEnabled = isInteractive
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.color = UIColor(color)
        guard coordinator.taxonID != range.taxonID else { return }
        coordinator.taxonID = range.taxonID

        mapView.removeOverlays(mapView.overlays)
        let overlay = MKMultiPolygon(range.polygons.compactMap(Self.polygon(from:)))
        mapView.addOverlay(overlay, level: .aboveRoads)

        var rect = overlay.boundingMapRect
        if rect.isNull || rect.isEmpty {
            rect = .world
        }
        let padding = isInteractive ? 40.0 : 16.0
        mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: padding, left: padding,
                                                                  bottom: padding, right: padding),
                                  animated: false)
    }

    private static func polygon(from polygon: RangeMap.Polygon) -> MKPolygon? {
        guard let outer = polygon.rings.first, outer.count >= 3 else { return nil }
        let holes = polygon.rings.dropFirst().filter { $0.count >= 3 }.map { ring in
            let coordinates = ring.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            return MKPolygon(coordinates: coordinates, count: coordinates.count)
        }
        let coordinates = outer.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        return MKPolygon(coordinates: coordinates, count: coordinates.count, interiorPolygons: holes)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var taxonID: Int?
        var color: UIColor = .systemGreen

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let multiPolygon = overlay as? MKMultiPolygon else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKMultiPolygonRenderer(multiPolygon: multiPolygon)
            renderer.fillColor = color.withAlphaComponent(0.4)
            renderer.strokeColor = color
            renderer.lineWidth = 1
            return renderer
        }
    }
}

/// Small, non-interactive map card shown on the animal page. Tap to open a full-screen map.
struct RangeMapCard: View {
    let animal: Animal
    let range: RangeMap
    let countryCount: Int
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Range Map").font(.title2.bold())
            Button {
                isExpanded = true
            } label: {
                RangeMapView(range: range, color: animal.group.color)
                    .frame(height: 240)
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.footnote.weight(.semibold))
                            .padding(8)
                            .glassEffect(.regular, in: .circle)
                            .padding(8)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show range map")
            Text("Where \(animal.displayName) is expected to occur, from the iNaturalist Open Range Map.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .fullScreenCover(isPresented: $isExpanded) {
            NavigationStack {
                RangeMapView(range: range, color: animal.group.color, isInteractive: true)
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle(animal.displayName)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") { isExpanded = false }
                        }
                        if countryCount > 0 {
                            ToolbarItem(placement: .status) {
                                Text("\(countryCount) countries")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
            }
        }
    }
}
