import Foundation
import Testing
@testable import AnimalGuide

@Suite("Observation CSV import")
struct ObservationCSVTests {
    private func observations(_ csv: String) throws -> [ObservationCSV.Observation] {
        try ObservationCSV(data: Data(csv.utf8)).observations
    }

    private let iNaturalist = "\u{FEFF}\"id\",taxon_id,observed_on,scientific_name,common_name,description,"
        + "place_guess,latitude,longitude,coordinates_obscured\r\n"
        + "309,4954,2026-06-01,Ardea cinerea,Grey Heron,\"At the pond, saw \"\"two\"\" birds\nNear reeds\","
        + "Lake Constance,50,8,true\r\n"
        + "310,,2026-06-02,,Some beetle,,,47.5,9.2,false\r\n"

    private let eBird = "Submission ID,Common Name,Scientific Name,Date,Location,Latitude,Longitude,"
        + "State/Province,Species Comments\n"
        + "S42,Grey Heron,Ardea cinerea,2026-06-02,\"Lake, north bank\",48,11,DE-BY,Hunting\n"
        + "S42,Mallard,Anas platyrhynchos,2026-06-02,\"Lake, north bank\",48,11,DE-BY,\n"

    @Test("iNaturalist: quoting, BOM, CRLF, multiline notes and obscured coordinates")
    func iNaturalistExport() throws {
        let rows = try observations(iNaturalist)
        #expect(rows.count == 2)
        let heron = rows[0]
        #expect(heron.taxonID == 4954)
        #expect(heron.scientificName == "Ardea cinerea")
        #expect(heron.label == "Grey Heron")
        #expect(heron.place == "Lake Constance")
        #expect(heron.notes == "At the pond, saw \"two\" birds\nNear reeds")
        // Obscured coordinates are a random point nearby: not used.
        #expect(heron.latitude == nil && heron.longitude == nil)
        #expect(heron.country == nil)
        let components = Calendar(identifier: .gregorian).dateComponents(in: .current, from: try #require(heron.date))
        #expect(components.year == 2026 && components.month == 6 && components.day == 1)

        let beetle = rows[1]
        #expect(beetle.taxonID == nil && beetle.scientificName == nil && beetle.label == "Some beetle")
        #expect(beetle.latitude == 47.5 && beetle.longitude == 9.2)
    }

    @Test("iNaturalist: the private position wins over the public one")
    func privateCoordinates() throws {
        let csv = "id,taxon_id,observed_on,latitude,longitude,private_latitude,private_longitude,geoprivacy\n"
            + "1,4954,2026-06-01,50.1,8.1,50.123,8.456,obscured\n"
            + "2,4954,2026-06-01,50.1,8.1,,,private\n"
            + "3,4954,2026-06-01,95,8.1,,,\n"
        let rows = try observations(csv)
        #expect(rows[0].latitude == 50.123 && rows[0].longitude == 8.456)
        #expect(rows[1].latitude == nil && rows[1].longitude == nil)
        // Out-of-range latitudes are dropped together with their longitude.
        #expect(rows[2].latitude == nil && rows[2].longitude == nil)
    }

    @Test("iNaturalist: the ID stays stable when the identification changes, also given as a URL")
    func stableINaturalistIDs() throws {
        let first = try observations(iNaturalist)
        let renamed = try observations(iNaturalist.replacingOccurrences(of: "Ardea cinerea", with: "Ardea alba"))
        #expect(renamed[0].id == first[0].id)
        #expect(first[0].id != first[1].id)
        let byURL = try observations("url,taxon_id,observed_on\nhttps://www.inaturalist.org/observations/309,1,2026-06-01\n")
        #expect(byURL[0].id == first[0].id)
    }

    @Test("eBird: country from the state code, place, coordinates and comments")
    func eBirdExport() throws {
        let rows = try observations(eBird)
        #expect(rows.count == 2)
        let heron = rows[0]
        #expect(heron.taxonID == nil)
        #expect(heron.scientificName == "Ardea cinerea" && heron.label == "Grey Heron")
        #expect(heron.country == "DE" && heron.place == "Lake, north bank")
        #expect(heron.latitude == 48 && heron.longitude == 11 && heron.notes == "Hunting")
        #expect(rows[1].notes == nil)
    }

    @Test("eBird: IDs are stable per checklist and species, and differ between species")
    func stableEBirdIDs() throws {
        let rows = try observations(eBird)
        let moved = try observations(eBird.replacingOccurrences(of: "Lake, north bank", with: "Lake trail"))
        #expect(moved[0].id == rows[0].id)
        #expect(rows[0].id != rows[1].id)
        let iNat = try observations(iNaturalist)
        #expect(!iNat.map(\.id).contains(rows[0].id))
    }

    @Test("Repeated identical rows without an ID still get distinct IDs")
    func repeatedRowsWithoutID() throws {
        let csv = "taxon_id,observed_on,scientific_name\n4954,2026-06-01,Ardea cinerea\n4954,2026-06-01,Ardea cinerea\n"
        let rows = try observations(csv)
        #expect(rows.count == 2 && rows[0].id != rows[1].id)
        #expect(try observations(csv).map(\.id) == rows.map(\.id))
    }

    @Test("Empty rows are skipped and unreadable dates stay empty")
    func emptyRowsAndBadDates() throws {
        let rows = try observations("id,taxon_id,observed_on\n1,4954,not a date\n,,\n")
        #expect(rows.count == 1)
        #expect(rows[0].date == nil)
    }

    @Test("Malformed CSV and unknown exports are rejected")
    func rejectsBadFiles() {
        #expect(throws: ObservationCSV.ImportError.self) {
            try observations("id,taxon_id,observed_on\n309,4954,\"unterminated")
        }
        let unknown = #expect(throws: ObservationCSV.ImportError.self) {
            try observations("name,date\nHeron,2026-06-01\n")
        }
        #expect(unknown.map { if case .unknownExport = $0 { true } else { false } } == true)
        let invalid = #expect(throws: ObservationCSV.ImportError.self) {
            try observations("id,taxon_id,observed_on\n1,\"a\"b,2026-06-01\n")
        }
        #expect(invalid.map { if case .invalidCSV = $0 { true } else { false } } == true)
    }
}
