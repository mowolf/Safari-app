import Foundation

/// Domestic animals that photo identification can name, although the catalog leaves them
/// out (DataPipeline/domestic_animals.tsv): without them a pet cat came out as a bobcat.
/// Their embeddings are appended to AnimalEmbeddings.bin by
/// DataPipeline/bioclip/add_domestic.py (from domestic_animals.json; keep both in sync).
/// They have no species page and can't be added as sightings.
struct DomesticAnimal: Sendable {
    let taxonID: Int
    let scientificName: String
    let name: String
    var group: AnimalGroup = .mammals

    static func named(_ taxonID: Int) -> DomesticAnimal? { byID[taxonID] }

    private static let byID: [Int: DomesticAnimal] = Dictionary(uniqueKeysWithValues: all.map { ($0.taxonID, $0) })

    private static let all: [DomesticAnimal] = [
        .init(taxonID: 118552, scientificName: "Felis catus", name: String(localized: "Domestic Cat")),
        .init(taxonID: 47144, scientificName: "Canis familiaris", name: String(localized: "Domestic Dog")),
        .init(taxonID: 74113, scientificName: "Bos taurus", name: String(localized: "Domestic Cattle")),
        .init(taxonID: 1645911, scientificName: "Bos taurus indicus", name: String(localized: "Zebu")),
        .init(taxonID: 889089, scientificName: "Bos grunniens", name: String(localized: "Domestic Yak")),
        .init(taxonID: 889027, scientificName: "Bos frontalis", name: String(localized: "Gayal")),
        .init(taxonID: 81925, scientificName: "Bubalus bubalis", name: String(localized: "Domestic Water Buffalo")),
        .init(taxonID: 209233, scientificName: "Equus caballus", name: String(localized: "Domestic Horse")),
        .init(taxonID: 148030, scientificName: "Equus asinus", name: String(localized: "Donkey")),
        .init(taxonID: 121578, scientificName: "Ovis aries", name: String(localized: "Domestic Sheep")),
        .init(taxonID: 123070, scientificName: "Capra hircus", name: String(localized: "Domestic Goat")),
        .init(taxonID: 324492, scientificName: "Sus scrofa domesticus", name: String(localized: "Domestic Pig")),
        .init(taxonID: 81542, scientificName: "Camelus dromedarius", name: String(localized: "Dromedary")),
        .init(taxonID: 524409, scientificName: "Camelus bactrianus", name: String(localized: "Bactrian Camel")),
        .init(taxonID: 121026, scientificName: "Lama glama", name: String(localized: "Llama")),
        .init(taxonID: 119405, scientificName: "Cavia porcellus", name: String(localized: "Guinea Pig")),
        .init(taxonID: 399272, scientificName: "Mustela furo", name: String(localized: "Ferret")),
        .init(taxonID: 143506, scientificName: "Bombyx mori", name: String(localized: "Domestic Silkmoth"),
              group: .insects),
    ]
}
