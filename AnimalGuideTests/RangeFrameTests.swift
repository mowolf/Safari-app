import MapKit
import Testing
@testable import AnimalGuide

@Suite("Range map frame")
@MainActor
struct RangeFrameTests {
    private func box(_ west: Double, _ south: Double, _ east: Double, _ north: Double) -> RangeMap.Polygon {
        let corners = [(south, west), (south, east), (north, east), (north, west)]
        return .init(rings: [corners.map { .init(latitude: $0.0, longitude: $0.1) }])
    }

    private func longitudes(_ polygons: [RangeMap.Polygon]) -> ClosedRange<Double> {
        let rect = RangeMapView.visibleRect(for: polygons)
        return MKMapPoint(x: rect.minX, y: rect.midY).coordinate.longitude
            ... MKMapPoint(x: rect.maxX, y: rect.midY).coordinate.longitude
    }

    @Test("A speck on another continent doesn't pull the map away")
    func speck() {
        let shown = longitudes([box(-122.5, 37.5, -122, 38), box(-15, -30, 45, 15)])
        #expect(abs(shown.lowerBound + 15) < 0.1)
        #expect(abs(shown.upperBound - 45) < 0.1)
    }

    @Test("Two real parts are both shown")
    func parts() {
        let shown = longitudes([box(-120, 30, -100, 45), box(0, 40, 30, 60)])
        #expect(abs(shown.lowerBound + 120) < 0.1)
        #expect(abs(shown.upperBound - 30) < 0.1)
    }

    @Test("A small island close by stays in view")
    func island() {
        let shown = longitudes([box(0, 0, 40, 30), box(41, 10, 41.5, 10.5)])
        #expect(abs(shown.upperBound - 41.5) < 0.1)
    }
}
