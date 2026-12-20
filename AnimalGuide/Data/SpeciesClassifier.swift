import Accelerate
import CoreML
import Foundation
import UIKit
import Vision

/// Identifies the species in a photo on the device with BioCLIP 2 (Imageomics, MIT License).
///
/// The image encoder (`BioCLIP2Image`, a compressed Core ML conversion of the ViT-L/14 image
/// tower) turns a photo into a 768-dim embedding. Each catalog has a table of species text
/// embeddings made offline (`DataPipeline/bioclip`), so the text encoder never runs here:
/// a species' visual score is the cosine between the photo and its text embedding. Scores
/// are then weighted by where and when the photo was taken (see `PhotoIdentification`).
///
/// The model ships in the bundle as parts (`BioCLIP2Image-*`), because GitHub refuses files
/// over 100 MB. The first use joins them into an `.mlpackage`, compiles it and keeps the
/// compiled model in Application Support.
actor SpeciesClassifier {
    static let shared = SpeciesClassifier()

    enum Failure: LocalizedError {
        case modelMissing, tableMissing, unreadableImage

        var errorDescription: String? {
            switch self {
            case .modelMissing: String(localized: "The identification model is not part of this version of the app.")
            case .tableMissing: String(localized: "The species list for identification is missing.")
            case .unreadableImage: String(localized: "The photo could not be read.")
            }
        }
    }

    /// BioCLIP's logit scale: softmax(100 · cosine) gives its probabilities.
    static let logitScale: Float = 100

    private var model: MLModel?
    private var tables: [Kingdom: SpeciesEmbeddingTable] = [:]

    // MARK: Model

    /// Bump when the bundled model changes, so the compiled copy is rebuilt.
    private static let modelVersion = "bioclip-2-v1"
    private static let modelName = "BioCLIP2Image"

    private func loadedModel() async throws -> MLModel {
        if let model { return model }
        let compiled = try await Self.compiledModelURL()
        let configuration = MLModelConfiguration()
        configuration.computeUnits = switch UserDefaults.standard.string(forKey: "PhotoIDComputeUnits") {
        case "cpuOnly": .cpuOnly
        case "cpuAndGPU": .cpuAndGPU
        case "cpuAndNeuralEngine": .cpuAndNeuralEngine
        default: .all
        }
        let model = try MLModel(contentsOf: compiled, configuration: configuration)
        self.model = model
        return model
    }

    /// Joins the bundled parts into an `.mlpackage` and compiles it, once per model version.
    private static var modelsFolder: URL {
        get throws {
            try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                        appropriateFor: nil, create: true)
                .appending(path: "Models", directoryHint: .isDirectory)
        }
    }

    private static var compiledURL: URL {
        get throws { try modelsFolder.appending(path: "\(modelName)-\(modelVersion).mlmodelc", directoryHint: .isDirectory) }
    }

    /// Whether the model was already compiled (for the device self-test's timings).
    func hasCompiledModel() -> Bool {
        (try? FileManager.default.fileExists(atPath: Self.compiledURL.path(percentEncoded: false))) ?? false
    }

    /// Deletes the compiled model, so the next use joins and compiles it again (self-test).
    func removeCompiledModel() {
        model = nil
        if let folder = try? Self.modelsFolder { try? FileManager.default.removeItem(at: folder) }
    }

    private static func compiledModelURL() async throws -> URL {
        let fileManager = FileManager.default
        let folder = try modelsFolder
        let compiled = try compiledURL
        if fileManager.fileExists(atPath: compiled.path(percentEncoded: false)) { return compiled }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        guard let manifest = Bundle.main.url(forResource: "\(modelName)-Manifest", withExtension: "json"),
              let spec = Bundle.main.url(forResource: "\(modelName)-model", withExtension: "mlspec") else {
            throw Failure.modelMissing
        }
        let parts = (0..<100).compactMap {
            Bundle.main.url(forResource: "\(modelName)-weight", withExtension: String(format: "bin%03d", $0))
        }
        guard !parts.isEmpty else { throw Failure.modelMissing }

        let package = fileManager.temporaryDirectory.appending(path: "\(modelName).mlpackage", directoryHint: .isDirectory)
        try? fileManager.removeItem(at: package)
        let data = package.appending(path: "Data/com.apple.CoreML", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: data.appending(path: "weights", directoryHint: .isDirectory),
                                        withIntermediateDirectories: true)
        try fileManager.copyItem(at: manifest, to: package.appending(path: "Manifest.json"))
        try fileManager.copyItem(at: spec, to: data.appending(path: "model.mlmodel"))
        let weights = data.appending(path: "weights/weight.bin")
        fileManager.createFile(atPath: weights.path(percentEncoded: false), contents: nil)
        let handle = try FileHandle(forWritingTo: weights)
        for part in parts {
            try handle.write(contentsOf: try Data(contentsOf: part, options: .mappedIfSafe))
        }
        try handle.close()
        defer { try? fileManager.removeItem(at: package) }

        let temporary = try await MLModel.compileModel(at: package)
        // Older compiled versions are no longer needed.
        for old in (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix(modelName) {
            try? fileManager.removeItem(at: old)
        }
        try fileManager.moveItem(at: temporary, to: compiled)
        return compiled
    }

    /// Compiles the model ahead of time (a few seconds on first use), e.g. when the flow opens.
    func prepare() async {
        _ = try? await loadedModel()
    }

    // MARK: Embedding

    /// The L2-normalized image embedding of a photo. Uses the center square and, when the
    /// Vision framework finds a clearly smaller subject, also a square around it (averaged).
    func embedding(of image: CGImage) async throws -> [Float] {
        let model = try await loadedModel()
        guard let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint else {
            throw Failure.modelMissing
        }
        var crops = [image]
        if !UserDefaults.standard.bool(forKey: "PhotoIDNoSubjectCrop"), let subject = Self.subjectCrop(of: image) { crops.append(subject) }
        var sum = [Float](repeating: 0, count: 768)
        for crop in crops {
            let value = try MLFeatureValue(cgImage: crop, constraint: constraint, options: [
                .cropAndScale: VNImageCropAndScaleOption.centerCrop.rawValue,
            ])
            let input = try MLDictionaryFeatureProvider(dictionary: ["image": value])
            let output = try Self.predict(model, input)
            guard let array = output.featureValue(for: "embedding")?.multiArrayValue else { throw Failure.modelMissing }
            let vector = Self.floats(array)
            vDSP.add(sum, vector, result: &sum)
        }
        return Self.normalized(sum)
    }

    /// Synchronous on purpose: runs on the actor, so the (non-Sendable) model never leaves it.
    private static func predict(_ model: MLModel, _ input: MLFeatureProvider) throws -> MLFeatureProvider {
        try model.prediction(from: input)
    }

    /// A square around the most salient object, when it covers clearly less than the image.
    private static func subjectCrop(of image: CGImage) -> CGImage? {
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first,
              let box = observation.salientObjects?.max(by: { $0.boundingBox.area < $1.boundingBox.area })?.boundingBox,
              box.area < 0.5 else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        // Vision's boxes are normalized with the origin at the bottom left.
        let rect = CGRect(x: box.minX * width, y: (1 - box.maxY) * height,
                          width: box.width * width, height: box.height * height)
        let side = min(max(rect.width, rect.height) * 1.3, min(width, height))
        guard side >= 112 else { return nil }
        let square = CGRect(x: min(max(rect.midX - side / 2, 0), width - side),
                            y: min(max(rect.midY - side / 2, 0), height - side),
                            width: side, height: side)
        return image.cropping(to: square.integral)
    }

    private static func floats(_ array: MLMultiArray) -> [Float] {
        let count = array.count
        switch array.dataType {
        case .float32:
            return array.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(count)) }
        case .float16:
            return array.withUnsafeBufferPointer(ofType: Float16.self) { $0.prefix(count).map(Float.init) }
        default:
            return (0..<count).map { array[$0].floatValue }
        }
    }

    static func normalized(_ vector: [Float]) -> [Float] {
        let norm = sqrt(vDSP.sumOfSquares(vector))
        return norm > 0 ? vDSP.divide(vector, norm) : vector
    }

    // MARK: Species tables

    func table(for kingdom: Kingdom) throws -> SpeciesEmbeddingTable {
        if let table = tables[kingdom] { return table }
        guard let url = Bundle.main.url(forResource: kingdom.embeddingsResource, withExtension: "bin") else {
            throw Failure.tableMissing
        }
        let table = try SpeciesEmbeddingTable(url: url)
        tables[kingdom] = table
        return table
    }

    /// The `limit` species of each kingdom that look most like the photo, by cosine.
    func visualMatches(for embedding: [Float], kingdoms: [Kingdom], limit: Int) throws -> [VisualMatch] {
        var matches: [VisualMatch] = []
        for kingdom in kingdoms {
            guard let table = try? table(for: kingdom) else { continue }
            matches += table.best(for: embedding, limit: limit).map {
                VisualMatch(taxonID: $0.taxonID, kingdom: kingdom, cosine: $0.cosine,
                            observations: $0.observations)
            }
        }
        return matches.sorted { $0.cosine > $1.cosine }
    }
}

struct VisualMatch: Sendable {
    let taxonID: Int
    let kingdom: Kingdom
    let cosine: Float
    /// iNaturalist observations worldwide, for the commonness prior.
    let observations: Int
}

extension Kingdom {
    /// The species text embeddings for photo identification.
    var embeddingsResource: String { self == .animals ? "AnimalEmbeddings" : "PlantEmbeddings" }
}

private extension CGRect {
    var area: CGFloat { width * height }
}

/// Species text embeddings of one catalog, as written by `DataPipeline/bioclip/export_table.py`.
///
/// Little-endian layout: "BCLP", version (u32), count n (u32), dim d (u32), input dim e (u32;
/// 0 = no projection), then a float32 [e × d] projection (row-major), int32 ids[n], uint32
/// observations[n], float32 scales[n] and int8 values[n × d]. A row is `scale · values`,
/// L2-normalized at export; a 768-dim image embedding is multiplied by the projection (when
/// there is one) and normalized before the dot products.
struct SpeciesEmbeddingTable: Sendable {
    let count: Int
    let dimension: Int
    let inputDimension: Int
    private let projection: [Float]
    private let ids: [Int32]
    private let observations: [UInt32]
    private let scales: [Float]
    private let values: Data

    struct Row: Sendable {
        let taxonID: Int
        let cosine: Float
        let observations: Int
    }

    init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        func u32(_ offset: Int) -> Int {
            Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian })
        }
        guard data.count > 20, data.prefix(4) == Data("BCLP".utf8), u32(4) == 1 else {
            throw SpeciesClassifier.Failure.tableMissing
        }
        count = u32(8)
        dimension = u32(12)
        inputDimension = u32(16)
        var offset = 20
        func array<T>(_ type: T.Type, _ n: Int) -> [T] {
            let size = n * MemoryLayout<T>.stride
            defer { offset += size }
            return data.withUnsafeBytes { raw in
                (0..<n).map { raw.loadUnaligned(fromByteOffset: offset + $0 * MemoryLayout<T>.stride, as: T.self) }
            }
        }
        projection = inputDimension > 0 ? array(Float.self, inputDimension * dimension) : []
        ids = array(Int32.self, count)
        observations = array(UInt32.self, count)
        scales = array(Float.self, count)
        guard data.count >= offset + count * dimension else { throw SpeciesClassifier.Failure.tableMissing }
        values = data[offset..<(offset + count * dimension)] // stays memory-mapped
    }

    /// The image embedding in the table's space (projected and normalized).
    func query(for embedding: [Float]) -> [Float] {
        guard inputDimension > 0 else { return embedding }
        var result = [Float](repeating: 0, count: dimension)
        // [1 × e] · [e × d]
        vDSP_mmul(embedding, 1, projection, 1, &result, 1, 1, vDSP_Length(dimension), vDSP_Length(inputDimension))
        return SpeciesClassifier.normalized(result)
    }

    /// Cosine of every row with the image embedding.
    func cosines(for embedding: [Float]) -> [Float] {
        let query = query(for: embedding)
        var result = [Float](repeating: 0, count: count)
        let chunk = 4096
        var block = [Float](repeating: 0, count: chunk * dimension)
        values.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: Int8.self)
            var start = 0
            while start < count {
                let rows = min(chunk, count - start)
                vDSP.convertElements(of: UnsafeBufferPointer(rebasing: bytes[(start * dimension)..<((start + rows) * dimension)]),
                                     to: &block[0..<(rows * dimension)])
                block.withUnsafeBufferPointer { blockPointer in
                    result.withUnsafeMutableBufferPointer { out in
                        // [rows × d] · [d × 1]
                        vDSP_mmul(blockPointer.baseAddress!, 1, query, 1, out.baseAddress! + start, 1,
                                  vDSP_Length(rows), 1, vDSP_Length(dimension))
                    }
                }
                start += rows
            }
        }
        vDSP.multiply(result, scales, result: &result)
        return result
    }

    func best(for embedding: [Float], limit: Int) -> [Row] {
        let cosines = cosines(for: embedding)
        let top = cosines.indices.sorted { cosines[$0] > cosines[$1] }.prefix(limit)
        return top.map { Row(taxonID: Int(ids[$0]), cosine: cosines[$0], observations: Int(observations[$0])) }
    }
}
