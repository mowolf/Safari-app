import Foundation
import Testing
@testable import AnimalGuide

@Suite("Animal finder")
struct AnimalFinderTests {
    private func traits(colors: [AnimalColor] = [], patterns: [AnimalPattern] = [], habitats: [Habitat] = [],
                        lifestyle: [Lifestyle] = [], activity: [Activity] = [], massGrams: Double? = nil,
                        lengthCentimeters: Double? = nil, wingspan: Double? = nil,
                        sources: [String] = []) -> AnimalTraits {
        var traits = AnimalTraits()
        traits.colors = colors
        traits.patterns = patterns
        traits.habitats = habitats
        traits.lifestyle = lifestyle
        traits.activity = activity
        traits.massGrams = massGrams
        traits.lengthCentimeters = lengthCentimeters
        traits.wingspanCentimeters = wingspan
        traits.sources = sources
        return traits
    }

    private func ids(_ criteria: FinderCriteria, _ animals: [Animal], _ traits: [Int: AnimalTraits]) -> [Int] {
        AnimalFinder(criteria: criteria).results(for: animals, traits: traits).map(\.id)
    }

    // MARK: Commonness and relatedness

    @Test("Commonness bonus grows with the logarithm of observations, capped at 2")
    func commonnessBonus() {
        #expect(AnimalFinder.commonnessBonus(makeAnimal(1, observations: 0)) == 0)
        #expect(abs(AnimalFinder.commonnessBonus(makeAnimal(1, observations: 9)) - 0.5) < 1e-9)
        #expect(abs(AnimalFinder.commonnessBonus(makeAnimal(1, observations: 99)) - 1) < 1e-9)
        #expect(abs(AnimalFinder.commonnessBonus(makeAnimal(1, observations: 999)) - 1.5) < 1e-9)
        #expect(AnimalFinder.commonnessBonus(makeAnimal(1, observations: 5_000_000)) == AnimalFinder.maxCommonnessBonus)
    }

    @Test("Relatedness: genus 5, family 4, order 2, class 0.5, unknown ranks never match")
    func relatedness() {
        let elephant = makeAnimal(1, className: "Mammalia", order: "Proboscidea", family: "Elephantidae",
                                  genus: "Loxodonta")
        let forestElephant = makeAnimal(2, className: "Mammalia", order: "Proboscidea", family: "Elephantidae",
                                        genus: "Loxodonta")
        let asianElephant = makeAnimal(3, className: "Mammalia", order: "Proboscidea", family: "Elephantidae",
                                       genus: "Elephas")
        let mammoth = makeAnimal(4, className: "Mammalia", order: "Proboscidea", family: "Other")
        let zebra = makeAnimal(5, className: "Mammalia", order: "Perissodactyla", family: "Equidae", genus: "Equus")
        let bird = makeAnimal(6, group: .birds, className: "Aves", order: "Passeriformes")
        #expect(AnimalFinder.relatedness(forestElephant, to: elephant) == 5)
        #expect(AnimalFinder.relatedness(asianElephant, to: elephant) == 4)
        #expect(AnimalFinder.relatedness(mammoth, to: elephant) == 2)
        #expect(AnimalFinder.relatedness(zebra, to: elephant) == 0.5)
        #expect(AnimalFinder.relatedness(bird, to: elephant) == 0)
        // Missing ranks (nil == nil) don't make animals relatives.
        #expect(AnimalFinder.relatedness(makeAnimal(7), to: makeAnimal(8)) == 0)
    }

    // MARK: Ranking

    @Test("Animals confirming every feature come before possible matches, however common")
    func confirmedFirst() {
        let confirmed = makeAnimal(1, observations: 0)
        let noData = makeAnimal(2, observations: 1_000_000)
        let results = AnimalFinder(criteria: FinderCriteria(colors: [.brown]))
            .results(for: [noData, confirmed], traits: [1: traits(colors: [.brown])])
        #expect(results.map(\.id) == [1, 2])
        #expect(results[0].isConfirmed && results[0].score == 1)
        #expect(!results[1].isConfirmed && results[1].unknown == 1)
    }

    @Test("A common animal outranks a rare one matching one feature better, not two")
    func commonnessAgainstScore() {
        let criteria = FinderCriteria(colors: [.brown, .white, .black])
        let common = makeAnimal(1, observations: 999)   // bonus 1.5
        let rareTwo = makeAnimal(2)
        let rareThree = makeAnimal(3)
        let traits = [1: traits(colors: [.brown]), 2: traits(colors: [.brown, .white]),
                      3: traits(colors: [.brown, .white, .black])]
        #expect(ids(criteria, [common, rareTwo], traits) == [1, 2])
        #expect(ids(criteria, [common, rareThree], traits) == [3, 1])
    }

    @Test("Ties keep the catalog order")
    func tiesKeepOrder() {
        let animals = [makeAnimal(3), makeAnimal(1), makeAnimal(2)]
        let traits = Dictionary(uniqueKeysWithValues: animals.map { ($0.id, traits(colors: [.grey])) })
        #expect(ids(FinderCriteria(colors: [.grey]), animals, traits) == [3, 1, 2])
    }

    @Test("Empty criteria list every animal, the most observed in the region first")
    func emptyCriteria() {
        let animals = [makeAnimal(2, observations: 1), makeAnimal(1, observations: 100)]
        #expect(FinderCriteria().isEmpty)
        #expect(ids(FinderCriteria(), animals, [:]) == [1, 2])
    }

    @Test("The group rules out animals of other groups")
    func groupFilter() {
        let animals = [makeAnimal(1, group: .birds), makeAnimal(2, group: .mammals)]
        #expect(ids(FinderCriteria(group: .birds), animals, [:]) == [1])
    }

    // MARK: Features

    @Test("Colours: each shared colour counts; no shared colour rules out")
    func colors() {
        let criteria = FinderCriteria(colors: [.black, .white])
        let animals = [makeAnimal(1), makeAnimal(2), makeAnimal(3)]
        let results = AnimalFinder(criteria: criteria).results(for: animals, traits: [
            1: traits(colors: [.black, .white, .red]), 2: traits(colors: [.white]), 3: traits(colors: [.green]),
        ])
        #expect(results.map(\.id) == [1, 2])
        #expect(results.map(\.score) == [2, 1])
    }

    @Test("Colours from male-only or illustration sources never rule an animal out")
    func uncertainColorSources() {
        let criteria = FinderCriteria(colors: [.red])
        let animals = [makeAnimal(1), makeAnimal(2)]
        let results = AnimalFinder(criteria: criteria).results(for: animals, traits: [
            1: traits(colors: [.blue], sources: ["OdonTraits Europe (male colours)"]),
            2: traits(colors: [.blue], sources: ["Han et al. 2026"]),
        ])
        #expect(results.map(\.id) == [1, 2])
        #expect(results.allSatisfy { $0.unknown == 1 && $0.score == 0 })
    }

    @Test("Size: exact class 2 points, one class off 0 points, further off rules out")
    func sizes() {
        // Mammal mass thresholds: 100 g, 5 kg, 40 kg, 400 kg.
        let criteria = FinderCriteria(sizes: [.medium])
        let animals = [makeAnimal(1), makeAnimal(2), makeAnimal(3), makeAnimal(4)]
        let results = AnimalFinder(criteria: criteria).results(for: animals, traits: [
            1: traits(massGrams: 20_000),     // medium
            2: traits(massGrams: 100_000),    // large
            3: traits(massGrams: 50),         // tiny
        ])
        #expect(results.map(\.id) == [1, 2, 4])
        #expect(results.map(\.score) == [2, 0, 0])
        #expect(results.map(\.isConfirmed) == [true, true, false])
    }

    @Test("An insect sized by wingspan only stays possible when the size is off")
    func insectWingspan() {
        let criteria = FinderCriteria(sizes: [.tiny])
        let moth = makeAnimal(1, group: .insects)
        let results = AnimalFinder(criteria: criteria).results(for: [moth], traits: [1: traits(wingspan: 10)])
        #expect(results.map(\.id) == [1])
        #expect(results[0].unknown == 1)
    }

    @Test("Patterns, lifestyle and activity never rule an animal out")
    func softFeatures() {
        let criteria = FinderCriteria(patterns: [.stripes], lifestyle: [.trees], activity: [.night])
        let animals = [makeAnimal(1), makeAnimal(2)]
        let results = AnimalFinder(criteria: criteria).results(for: animals, traits: [
            1: traits(patterns: [.stripes], lifestyle: [.trees], activity: [.night]),
            2: traits(patterns: [.spots], lifestyle: [.ground], activity: [.day]),
        ])
        #expect(results.map(\.id) == [1, 2])
        #expect(results[0].score == 3 && results[0].isConfirmed)
        #expect(results[1].score == 0 && results[1].unknown == 3)
    }

    @Test("Burrowers count as ground animals and birds as flying")
    func lifestyleFilterValues() {
        let mole = traits(lifestyle: [.underground])
        #expect(Lifestyle.filterValues(of: mole, group: .mammals) == [.ground])
        #expect(Lifestyle.filterValues(of: AnimalTraits(), group: .birds) == [.air])
    }

    @Test("Landscapes rule out, except when only towns are chosen")
    func landscapes() {
        let animals = [makeAnimal(1), makeAnimal(2)]
        let traits = [1: traits(habitats: [.forest]), 2: traits(habitats: [.desert])]
        #expect(ids(FinderCriteria(landscapes: [.forest]), animals, traits) == [1])
        let towns = AnimalFinder(criteria: FinderCriteria(landscapes: [.town])).results(for: animals, traits: traits)
        #expect(towns.map(\.id) == [1, 2])
        #expect(towns.allSatisfy { !$0.isConfirmed })
    }

    @Test("Location: in range matches, mapped elsewhere rules out, no map stays possible")
    func location() {
        let point = GeoPoint(latitude: -1.5, longitude: 35.1)
        let match = LocationMatch(point: point, name: nil, taxonIDs: [1], mappedTaxonIDs: [1, 2])
        let animals = [makeAnimal(3), makeAnimal(2), makeAnimal(1)]
        let results = AnimalFinder(criteria: FinderCriteria(location: match)).results(for: animals, traits: [:])
        #expect(results.map(\.id) == [1, 3])
        #expect(results[0].score == 2 && results[0].isConfirmed)
        #expect(results[1].unknown == 1)
    }

    // MARK: Similar animals

    @Test("Similar animals: the animal itself is left out and relatives lead")
    func similarAnimals() {
        let elephant = makeAnimal(1, className: "Mammalia", order: "Proboscidea", family: "Elephantidae",
                                  genus: "Loxodonta")
        let zebra = makeAnimal(2, className: "Mammalia", order: "Perissodactyla", genus: "Equus",
                               observations: 100_000)
        let forest = makeAnimal(3, className: "Mammalia", order: "Proboscidea", family: "Elephantidae",
                                genus: "Loxodonta")
        let asian = makeAnimal(4, className: "Mammalia", order: "Proboscidea", family: "Elephantidae",
                               genus: "Elephas")
        let grey = traits(colors: [.grey])
        let criteria = FinderCriteria(similarTo: elephant, traits: grey)
        // Every candidate is confirmed grey; the zebra's 2-point commonness bonus can't beat genus or family.
        let results = AnimalFinder(criteria: criteria).results(
            for: [elephant, zebra, forest, asian], traits: [1: grey, 2: grey, 3: grey, 4: grey])
        #expect(results.map(\.id) == [3, 4, 2])
    }

    @Test("Similar animals: one ranking where a missing feature costs half a point")
    func similarUnknownPenalty() {
        let source = makeAnimal(1, genus: "A")
        let relativeWithoutData = makeAnimal(2, genus: "A")
        let strangerWithData = makeAnimal(3, genus: "B")
        var criteria = FinderCriteria(colors: [.brown])
        criteria.relatedTo = source
        let results = AnimalFinder(criteria: criteria).results(
            for: [strangerWithData, relativeWithoutData], traits: [3: traits(colors: [.brown])])
        // Relative: 0 + 5 - 0.5 = 4.5, ahead of the confirmed stranger's 1 point.
        #expect(results.map(\.id) == [2, 3])
        #expect(results[0].relatedness == 4.5)
    }

    @Test("Criteria for similar animals copy the animal's features")
    func criteriaFromAnimal() {
        let lion = makeAnimal(1, group: .mammals)
        let lionTraits = traits(colors: [.brown, .orange], patterns: [.spots], habitats: [.grassland],
                                lifestyle: [.ground], activity: [.night, .twilight], massGrams: 190_000)
        let criteria = FinderCriteria(similarTo: lion, traits: lionTraits)
        #expect(criteria.group == .mammals)
        #expect(criteria.relatedTo == lion)
        #expect(criteria.sizes == [.large])
        #expect(criteria.colors == [.brown, .orange])
        #expect(criteria.patterns == [.spots])
        #expect(criteria.landscapes == [.grassland])
        #expect(criteria.lifestyle == [.ground])
        #expect(criteria.activity == [.night, .twilight])
        #expect(criteria.featureCount == 6)

        let bare = FinderCriteria(similarTo: lion, traits: nil)
        #expect(bare.group == .mammals && bare.relatedTo == lion && bare.featureCount == 0)
    }

    // MARK: Tally, options and preview

    @Test("The tally counts what results(for:) returns")
    func tallyMatchesResults() {
        let animals = (1...6).map { makeAnimal($0, group: $0.isMultiple(of: 3) ? .birds : .mammals) }
        let traits: [Int: AnimalTraits] = [1: traits(colors: [.red]), 2: traits(colors: [.blue]),
                                           3: traits(colors: [.red]), 5: traits(colors: [.red, .blue])]
        let criteria = FinderCriteria(group: .mammals, colors: [.red])
        let finder = AnimalFinder(criteria: criteria)
        let results = finder.results(for: animals, traits: traits)
        let tally = finder.tally(for: animals, traits: traits)
        #expect(tally.total == results.count)
        #expect(tally.confirmed == results.filter(\.isConfirmed).count)
        #expect(tally == AnimalFinder.Tally(total: 3, confirmed: 2))
    }

    @Test("Options toggle on and off; another group replaces the group")
    func optionToggling() {
        var criteria = FinderCriteria()
        criteria = FinderOption.color(.red).toggled(in: criteria)
        criteria = FinderOption.color(.blue).toggled(in: criteria)
        #expect(criteria.colors == [.red, .blue])
        #expect(FinderOption.color(.red).isSelected(in: criteria))
        criteria = FinderOption.color(.red).toggled(in: criteria)
        #expect(criteria.colors == [.blue])

        criteria = FinderOption.group(.birds).toggled(in: criteria)
        #expect(criteria.group == .birds)
        criteria = FinderOption.group(.mammals).toggled(in: criteria)
        #expect(criteria.group == .mammals)
        criteria = FinderOption.group(.mammals).toggled(in: criteria)
        #expect(criteria.group == nil)

        for option in [FinderOption.pattern(.spots), .landscape(.sea), .lifestyle(.air), .activity(.day)] {
            let on = option.toggled(in: FinderCriteria())
            #expect(option.isSelected(in: on))
            #expect(option.toggled(in: on).isEmpty)
        }
    }

    @Test("The preview marks options that change nothing or leave no confirmed match as useless")
    func preview() throws {
        let animals = [makeAnimal(1), makeAnimal(2), makeAnimal(3)]
        let traits: [Int: AnimalTraits] = [1: traits(colors: [.red]), 2: traits(colors: [.blue]),
                                           3: traits(colors: [.red, .blue])]
        let criteria = FinderCriteria(colors: [.red])
        let current = AnimalFinder(criteria: criteria).tally(for: animals, traits: traits)
        let options: [FinderOption] = [.color(.red), .color(.blue), .color(.green), .pattern(.spots)]
        let preview = FinderPreview(criteria: criteria, current: current, options: options,
                                    animals: animals, traits: traits)
        let effects = try #require(preview).effects
        #expect(effects[.color(.red)] == nil) // already chosen
        // Red or blue: all three confirmed, the matches change.
        #expect(effects[.color(.blue)]?.confirmed == 3)
        #expect(effects[.color(.blue)]?.isUseless == false)
        // Red or green: the same animals as now.
        #expect(effects[.color(.green)]?.isUseless == true)
        // No animal has pattern data: nothing would be confirmed.
        #expect(effects[.pattern(.spots)]?.confirmed == 0)
        #expect(effects[.pattern(.spots)]?.isUseless == true)
    }
}
