import Foundation

func observations(_ csv: String) throws -> [ObservationCSV.Observation] {
    try ObservationCSV(data: Data(csv.utf8)).observations
}

let iNat = "\u{FEFF}\"id\",taxon_id,observed_on,scientific_name,description,latitude,longitude,coordinates_obscured\r\n"
    + "309,4954,2026-06-01,Ardea cinerea,\"At the pond, saw \"\"two\"\" birds\nNear reeds\",50,8,true\r\n"
let inatRows = try observations(iNat)
precondition(inatRows.count == 1)
let inatRow = inatRows[0]
precondition(inatRow.taxonID == 4954)
precondition(inatRow.scientificName == "Ardea cinerea")
precondition(inatRow.date != nil)
precondition(inatRow.notes == "At the pond, saw \"two\" birds\nNear reeds")
precondition(inatRow.latitude == nil && inatRow.longitude == nil)
let renamed = try observations(iNat.replacingOccurrences(of: "Ardea cinerea", with: "Ardea alba"))
precondition(renamed[0].id == inatRow.id)

let eBird = "Submission ID,Common Name,Scientific Name,Date,Location,Latitude,Longitude,State/Province,Species Comments\n"
    + "S42,Grey Heron,Ardea cinerea,2026-06-02,\"Lake, north bank\",48,11,DE-BY,Hunting\n"
let ebirdRows = try observations(eBird)
precondition(ebirdRows.count == 1)
let ebirdRow = ebirdRows[0]
precondition(ebirdRow.scientificName == "Ardea cinerea")
precondition(ebirdRow.country == "DE" && ebirdRow.place == "Lake, north bank")
precondition(ebirdRow.latitude == 48 && ebirdRow.longitude == 11 && ebirdRow.notes == "Hunting")
let repeated = try observations(eBird.replacingOccurrences(of: "Lake, north bank", with: "Lake trail"))
precondition(repeated[0].id == ebirdRow.id && ebirdRow.id != inatRow.id)

do {
    _ = try observations("id,taxon_id,observed_on\n309,4954,\"unterminated")
    preconditionFailure("Malformed CSV should fail")
} catch ObservationCSV.ImportError.invalidCSV {
    print("Observation CSV cases passed.")
}
