import SwiftUI
import MapKit

/// Draws a taxon's range map as a single multi-polygon overlay on an MKMapView.
struct RangeMapView: UIViewRepresentable {
    let range: RangeMap
    let color: Color
    /// Full screen: compass, scale and a wider margin around the range.
    var isInteractive = false
    /// Can be moved with two fingers and zoomed in place (the card on the animal page): one
    /// finger keeps scrolling the page and swiping between animals.
    var isPannable = false

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> FittingMapView {
        let mapView = FittingMapView()
        mapView.padding = isInteractive ? 40 : 16
        mapView.refitsOnResize = !isInteractive
        mapView.delegate = context.coordinator
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        mapView.pointOfInterestFilter = .excludingAll
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        mapView.showsCompass = isInteractive
        mapView.showsScale = isInteractive
        mapView.isUserInteractionEnabled = isInteractive || isPannable
        if isPannable && !isInteractive {
            mapView.isScrollEnabled = false
            let pan = UIPanGestureRecognizer(target: context.coordinator,
                                             action: #selector(Coordinator.twoFingerPan(_:)))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.delegate = context.coordinator
            mapView.addGestureRecognizer(pan)
        }
        return mapView
    }

    func updateUIView(_ mapView: FittingMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.color = UIColor(color)
        guard coordinator.taxonID != range.taxonID else { return }
        coordinator.taxonID = range.taxonID

        mapView.removeOverlays(mapView.overlays)
        let overlay = MKMultiPolygon(range.polygons.compactMap(Self.polygon(from:)))
        mapView.addOverlay(overlay, level: .aboveRoads)

        // Fitted once the view has its size: a rect set on a zero-sized map is
        // ignored, which left every map showing the default region over Africa.
        mapView.fit(Self.visibleRect(for: range.polygons))
    }

    /// The part of the map to show for a range: all of it, or its main part when tiny far-away
    /// pieces (often from zoo animals: a speck in California for the African elephant) would at
    /// least double the area shown.
    static func visibleRect(for polygons: [RangeMap.Polygon]) -> MKMapRect {
        let full = boundingRect(of: polygons)
        let main = boundingRect(of: polygons.mainPart)
        return main.width * main.height < full.width * full.height / 2 ? main : full
    }

    /// Bounding rect of polygons. A range crossing the 180° meridian (eastern Russia,
    /// Pacific islands) gets a rect that continues past it instead of spanning the globe.
    private static func boundingRect(of polygons: [RangeMap.Polygon]) -> MKMapRect {
        let world = MKMapSize.world.width
        var minX = Double.infinity, maxX = -Double.infinity
        var minShifted = Double.infinity, maxShifted = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for polygon in polygons {
            for point in polygon.rings.first ?? [] {
                let mapPoint = MKMapPoint(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
                let shifted = mapPoint.x < world / 2 ? mapPoint.x + world : mapPoint.x
                minX = min(minX, mapPoint.x); maxX = max(maxX, mapPoint.x)
                minShifted = min(minShifted, shifted); maxShifted = max(maxShifted, shifted)
                minY = min(minY, mapPoint.y); maxY = max(maxY, mapPoint.y)
            }
        }
        guard minX.isFinite, minY.isFinite else { return .world }
        if maxShifted - minShifted < maxX - minX {
            minX = minShifted
            maxX = maxShifted
        }
        let rect = MKMapRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        // Keep tiny ranges from zooming in to street level.
        let minimum = world / 200
        return rect.insetBy(dx: min(0, (rect.width - minimum) / 2), dy: min(0, (rect.height - minimum) / 2))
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
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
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

        /// Moves the map with the two fingers (the map's own one-finger scrolling is off).
        @objc func twoFingerPan(_ gesture: UIPanGestureRecognizer) {
            guard let mapView = gesture.view as? MKMapView, gesture.state == .changed else { return }
            let translation = gesture.translation(in: mapView)
            let center = CGPoint(x: mapView.bounds.midX - translation.x, y: mapView.bounds.midY - translation.y)
            mapView.setCenter(mapView.convert(center, toCoordinateFrom: mapView), animated: false)
            gesture.setTranslation(.zero, in: mapView)
        }

        /// Pinching and moving at once, like in Maps.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// Map view that shows a rect as soon as it has a size, and (if `refitsOnResize`) again when the size changes.
final class FittingMapView: MKMapView {
    var padding: CGFloat = 16
    var refitsOnResize = false
    private var targetRect: MKMapRect?
    private var fittedSize: CGSize = .zero

    func fit(_ rect: MKMapRect) {
        targetRect = rect
        fittedSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let targetRect, bounds.width > padding * 2, bounds.height > padding * 2,
              bounds.size != fittedSize else { return }
        fittedSize = bounds.size
        if !refitsOnResize { self.targetRect = nil }
        setVisibleMapRect(targetRect, edgePadding: UIEdgeInsets(top: padding, left: padding,
                                                                bottom: padding, right: padding),
                          animated: false)
    }
}

/// Map card shown on the animal page: drag and zoom it in place, or open it full screen.
struct RangeMapCard: View {
    let animal: Animal
    let range: RangeMap
    let countryCount: Int
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Range Map").font(.title2.bold())
            RangeMapView(range: range, color: animal.group.color, isPannable: true)
                .frame(height: 240)
                .clipShape(.rect(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    Button {
                        isExpanded = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.footnote.weight(.semibold))
                            .padding(8)
                            .glassEffect(.regular, in: .circle)
                            .padding(8)
                            .contentShape(.rect) // the padding counts as the tap target
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show range map")
                }
            VStack(alignment: .leading, spacing: 2) {
                if range.source == "gard" {
                    Text("Where \(animal.displayName) lives, from the GARD reptile range maps (Roll et al.).")
                } else {
                    Text("Where \(animal.displayName) is expected to occur, from the iNaturalist Open Range Map.")
                }
                Text("Move the map with two fingers.")
            }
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
