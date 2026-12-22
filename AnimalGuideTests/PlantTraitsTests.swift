import Foundation
import Testing
@testable import AnimalGuide

@Suite("Plant traits")
struct PlantTraitsTests {
    private let symbols = Calendar.current.shortStandaloneMonthSymbols

    @Test("Month digits are parsed only when there are twelve")
    func months() {
        #expect(PlantTraits.months("000136984100") == [0, 0, 0, 1, 3, 6, 9, 8, 4, 1, 0, 0])
        #expect(PlantTraits.months("00013698410") == nil)
        #expect(PlantTraits.months("00013698410x") == nil)
        #expect(PlantTraits.months(nil) == nil)
    }

    @Test("Season text covers the months at a third of the peak or more")
    func seasonText() {
        #expect(PlantTraits.seasonText([0, 0, 0, 1, 3, 6, 9, 8, 4, 1, 0, 0]) == "\(symbols[4])–\(symbols[8])")
        #expect(PlantTraits.seasonText(Array(repeating: 0, count: 12)) == nil)
        #expect(PlantTraits.seasonText(Array(repeating: 5, count: 12)) == String(localized: "All year"))
        // A single month, and a run across the new year stays whole.
        #expect(PlantTraits.seasonText([0, 0, 0, 0, 0, 9, 0, 0, 0, 0, 0, 0]) == symbols[5])
        #expect(PlantTraits.seasonText([9, 5, 0, 0, 0, 0, 0, 0, 0, 0, 4, 7]) == "\(symbols[10])–\(symbols[1])")
        let twoRuns = PlantTraits.seasonText([0, 0, 6, 9, 5, 0, 0, 0, 7, 0, 0, 0])
        #expect(twoRuns == ["\(symbols[2])–\(symbols[4])", symbols[8]].formatted(.list(type: .and)))
    }

    @Test("Native in one region wins when regions are merged")
    func mergedStatus() {
        #expect(NativeStatus.merged(.introduced, .native) == .native)
        #expect(NativeStatus.merged(.native, nil) == .native)
        #expect(NativeStatus.merged(.introduced, .introduced) == .introduced)
        #expect(NativeStatus.merged(nil, .introduced) == .introduced)
        #expect(NativeStatus.merged(nil, nil) == nil)
    }

    @Test("Invasive is the stronger introduced status")
    func mergedInvasive() {
        #expect(NativeStatus.merged(.introduced, .invasive) == .invasive)
        #expect(NativeStatus.merged(.invasive, .native) == .native)
        #expect(NativeStatus.merged(nil, .invasive) == .invasive)
        #expect(NativeStatus.invasive.isIntroduced && NativeStatus.introduced.isIntroduced)
        #expect(!NativeStatus.native.isIntroduced)
    }

    @Test("Interaction relations match the pipeline's names (globi.py)")
    func interactionRelations() {
        #expect(InteractionRelation.allCases.map(\.rawValue)
                == ["eats", "visits_flowers", "lives_on", "eaten_by", "flowers_visited_by", "host_of"])
        #expect(Kingdom(rawValue: "plants") == .plants && Kingdom(rawValue: "animals") == .animals)
    }

    @Test("Origin sources name GRIIS for animals, WCVP for plants")
    func originSources() {
        let animal = PlantTraitsSection.sourceNote(traits: nil, statuses: ["country:US": .invasive], isPlant: false)
        #expect(animal?.contains("GRIIS") == true)
        #expect(animal?.contains("WCVP") == false)
        let plant = PlantTraitsSection.sourceNote(traits: nil, statuses: ["country:DE": .introduced], isPlant: true)
        #expect(plant?.contains("WCVP") == true)
        #expect(plant?.contains("GRIIS") == false)
        #expect(PlantTraitsSection.sourceNote(traits: nil, statuses: [:], isPlant: false) == nil)
        let season = PlantTraitsSection.sourceNote(traits: nil, statuses: [:], isPlant: false, hasSeason: true)
        #expect(season?.contains("iNaturalist") == true)
    }

    @Test("Pipeline keywords map to the app's values")
    func keywords() {
        let uses: [PlantUse] = AnimalTraits.list("fruit,spice,wood,unknown")
        #expect(uses == [.fruit, .spice, .wood])
        let prints: [SporePrintColor] = AnimalTraits.list("olive-brown,white")
        #expect(prints == [.oliveBrown, .white])
        let edibility: [Edibility] = AnimalTraits.list("deadly")
        #expect(edibility.first?.isDangerous == true)
    }

    @Test("Empty traits have no content")
    func isEmpty() {
        #expect(PlantTraits().isEmpty)
        #expect(!PlantTraits(uses: [.fruit]).isEmpty)
        #expect(PlantTraits(hymenium: [.gills]).hasMushroomFeatures)
    }
}
