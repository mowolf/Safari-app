import Foundation
import Photos
import UIKit
import Vision

/// Which library photos show an animal and which a plant or fungus, so the photo picker can
/// offer those first. Uses the Vision framework's built-in scene classifier on a small
/// thumbnail (on the device, a few milliseconds per photo) and remembers each photo's verdict
/// by its local identifier and modification date, so a photo is only looked at once.
actor NaturePhotoFilter {
    static let shared = NaturePhotoFilter()

    /// Bump when the labels or thresholds change: earlier verdicts are then discarded.
    private static let version = 2

    struct Verdict: Codable, Sendable {
        /// The photo's modification date (seconds since 1970) when it was classified.
        var modified: Double
        var contents: Contents
    }

    /// What a photo shows; both for a bird in a tree, neither for a car.
    struct Contents: Codable, Sendable, Equatable {
        var animals = false
        var plants = false

        func shows(_ kingdom: Kingdom) -> Bool { kingdom == .animals ? animals : plants }
    }

    private var verdicts: [String: Verdict]?
    private var unsavedCount = 0

    private static var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "NaturePhotoFilter-v\(version).json")
    }

    /// All remembered verdicts, by local identifier.
    func allVerdicts() -> [String: Verdict] {
        loaded()
    }

    func record(_ contents: Contents, for localIdentifier: String, modified: Double) {
        _ = loaded()
        verdicts?[localIdentifier] = Verdict(modified: modified, contents: contents)
        unsavedCount += 1
        if unsavedCount >= 500 { save() }
    }

    func save() {
        guard unsavedCount > 0, let verdicts, let url = Self.cacheURL,
              let data = try? JSONEncoder().encode(verdicts) else { return }
        try? data.write(to: url, options: .atomic)
        unsavedCount = 0
    }

    private func loaded() -> [String: Verdict] {
        if let verdicts { return verdicts }
        var all: [String: Verdict] = [:]
        if let url = Self.cacheURL, let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: Verdict].self, from: data) {
            all = decoded
        } else if let old = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            // Version 1 did not tell animals and plants apart.
            try? FileManager.default.removeItem(at: old.appending(path: "NaturePhotoFilter-v1.json"))
        }
        verdicts = all
        return all
    }

    static func modificationStamp(of asset: PHAsset) -> Double {
        (asset.modificationDate ?? asset.creationDate)?.timeIntervalSince1970 ?? 0
    }

    // MARK: Classification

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

    static func contents(of labels: [(name: String, confidence: Float)]) -> Contents {
        func reaches(_ thresholds: [String: Float]) -> Bool {
            labels.contains { label in thresholds[label.name].map { label.confidence >= $0 } ?? false }
        }
        return Contents(animals: reaches(animalThresholds), plants: reaches(plantThresholds))
    }

    /// Whether the photo shows an animal, and a plant or fungus; nil when no thumbnail is on the
    /// device or Vision fails. Synchronous and slow-ish: call it off the main actor.
    static func contents(localIdentifier: String) -> Contents? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject,
              let image = thumbnail(of: asset), let cgImage = image.cgImage else { return nil }
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation(of: image), options: [:])
        guard (try? handler.perform([request])) != nil, let observations = request.results else { return nil }
        return contents(of: observations.map { ($0.identifier, $0.confidence) })
    }

    private final class ImageBox: @unchecked Sendable {
        var image: UIImage?
    }

    /// A small thumbnail that is already on the device (no iCloud download while scanning).
    private static func thumbnail(of asset: PHAsset) -> UIImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        let box = ImageBox()
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 360, height: 360),
                                              contentMode: .aspectFit, options: options) { @Sendable image, _ in
            box.image = image
        }
        return box.image
    }

    private static func orientation(of image: UIImage) -> CGImagePropertyOrientation {
        switch image.imageOrientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
