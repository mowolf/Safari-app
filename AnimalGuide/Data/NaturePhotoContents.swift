import Foundation

/// What a photo shows, from the Vision framework's scene labels (`VNClassifyImageRequest`):
/// both for a bird in a tree, neither for a car. Used by the photo picker's filter
/// (`NaturePhotoFilter`) and by the Mac tool Batch Classify.
struct NaturePhotoContents: Codable, Sendable, Equatable {
    var animals = false
    var plants = false

    init(animals: Bool = false, plants: Bool = false) {
        self.animals = animals
        self.plants = plants
    }

    /// Whether the labels (identifier and confidence) reach an animal's or a plant's threshold.
    init(labels: [(name: String, confidence: Float)]) {
        func reaches(_ thresholds: [String: Float]) -> Bool {
            labels.contains { label in thresholds[label.name].map { label.confidence >= $0 } ?? false }
        }
        self.init(animals: reaches(Self.animalThresholds), plants: reaches(Self.plantThresholds))
    }

    func shows(_ kingdom: Kingdom) -> Bool { kingdom == .animals ? animals : plants }

    /// Vision labels that mean an animal, with the confidence each needs.
    private static let animalThresholds: [String: Float] = {
        let animals = ["animal", "bird", "mammal", "insect", "reptile", "amphibian", "fish", "arachnid",
                       "spider", "crustacean", "mollusk", "invertebrate", "butterfly", "bee", "ladybug",
                       "dragonfly", "beetle", "caterpillar", "snail", "frog", "toad", "lizard", "snake",
                       "turtle", "crocodile", "alligator", "cat", "dog", "horse", "cattle", "sheep", "goat",
                       "pig", "deer", "elephant", "giraffe", "zebra", "lion", "tiger", "bear", "monkey",
                       "ape", "rodent", "squirrel", "rabbit", "fox", "wolf", "whale", "dolphin", "seal",
                       "shark", "jellyfish", "starfish", "crab", "owl", "duck", "goose", "swan", "parrot",
                       "penguin", "raptor", "songbird", "chicken", "pigeon", "hummingbird", "flamingo"]
        return Dictionary(uniqueKeysWithValues: animals.map { ($0, 0.15) })
    }()

    /// Vision labels that mean a plant or fungus. Trees, grass and foliage are in most outdoor
    /// photos, so they need more.
    private static let plantThresholds: [String: Float] = {
        var thresholds: [String: Float] = [:]
        let plantsAndFungi = ["flower", "mushroom", "fungus", "cactus", "succulent", "orchid", "sunflower",
                              "rose", "tulip", "daisy", "lily", "fern", "moss", "blossom", "berry"]
        for label in plantsAndFungi { thresholds[label] = 0.2 }
        for label in ["plant", "tree", "foliage", "houseplant", "shrub", "leaf", "palm_tree"] {
            thresholds[label] = 0.4
        }
        return thresholds
    }()
}
