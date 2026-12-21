import CoreGraphics
import Foundation
import ImageIO

/// Device check for photo identification, started with the launch argument `-PhotoIDSelfTest`.
///
/// Runs every JPEG in Documents/PhotoIDTest through the model and the ranking and prints the
/// timings, memory and top suggestions to stdout (read with `xcrun devicectl device process
/// launch --console`). File names: `<expected taxon id>_<label>[@<lat>,<lng>][~<yyyy-mm-dd>].jpg`;
/// the place and date, when given, are used for the location and nearby priors. Photos
/// without an animal or plant start with `0_`.
///
/// Options (launch arguments, read through UserDefaults): `-PhotoIDComputeUnits all|cpuOnly|
/// cpuAndGPU|cpuAndNeuralEngine` (in `SpeciesClassifier`), `-PhotoIDNoSubjectCrop YES`,
/// `-PhotoIDFolder <name>` (another folder in Documents).
enum PhotoIdentificationSelfTest {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-PhotoIDSelfTest") }

    @MainActor
    static func run(libraries: [AnimalLibrary]) async {
        func log(_ text: String) { print("[PhotoID] \(text)"); fflush(stdout) }
        let clock = ContinuousClock()
        func seconds(_ duration: Duration) -> String {
            String(format: "%.3f s", Double(duration.components.attoseconds) / 1e18 + Double(duration.components.seconds))
        }

        log("start, memory \(memory())")
        var start = clock.now
        await SpeciesClassifier.shared.prepare()
        log("model load \(seconds(clock.now - start)), memory \(memory())")

        for library in libraries {
            start = clock.now
            await library.load()
            log("catalog \(library.kingdom) \(seconds(clock.now - start))")
        }

        let folderName = UserDefaults.standard.string(forKey: "PhotoIDFolder") ?? "PhotoIDTest"
        let folder = URL.documentsDirectory.appending(path: folderName, directoryHint: .isDirectory)
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        log("\(files.count) photos in \(folder.path(percentEncoded: false))")

        var top1 = 0, top5 = 0, visualTop1 = 0, visualTop5 = 0
        var negatives = 0, negativesHidden = 0, hidden = 0, hiddenRight = 0
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            // "0_…" photos show no animal or plant.
            let expected = Int(name.prefix { $0.isNumber }).flatMap { $0 == 0 ? nil : $0 }
            var point: GeoPoint?
            var date: Date?
            let base = name.split(separator: "~").first.map(String.init) ?? name
            if name.contains("~"), let day = name.split(separator: "~").last {
                date = try? Date(String(day), strategy: .iso8601.year().month().day())
            }
            if let at = base.split(separator: "@").last, base.contains("@") {
                let parts = at.split(separator: ",").compactMap { Double($0) }
                if parts.count == 2 { point = GeoPoint(latitude: parts[0], longitude: parts[1]) }
            }
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                log("\(name): unreadable"); continue
            }
            do {
                start = clock.now
                let embedding = try await SpeciesClassifier.shared.embedding(of: image)
                let embedTime = clock.now - start
                start = clock.now
                let visual = try await SpeciesClassifier.shared.visualMatches(
                    for: embedding, kingdoms: libraries.map(\.kingdom), limit: 5)
                let matchTime = clock.now - start
                start = clock.now
                let results = try await PhotoIdentification.identify(
                    image, context: .init(point: point, date: date), libraries: libraries, limit: 5)
                let totalTime = clock.now - start

                let ids = results.map(\.taxonID)
                if let expected {
                    if ids.first == expected { top1 += 1 }
                    if ids.contains(expected) { top5 += 1 }
                    if visual.first?.taxonID == expected { visualTop1 += 1 }
                    if visual.prefix(5).contains(where: { $0.taxonID == expected }) { visualTop5 += 1 }
                }
                var lines: [String] = []
                for result in results {
                    let animal = try? await libraries.first { $0.kingdom == result.kingdom }?.animal(id: result.taxonID)
                    let name = animal.map { $0.isDomestic ? "\($0.displayName) [domestic]" : $0.displayName }
                    let mark = result.taxonID == expected ? "*" : " "
                    lines.append(String(format: "   %@ %3.0f%%  cos %.3f  %@ (%d)%@%@", mark, result.probability * 100,
                                        result.cosine, name ?? "?", result.taxonID,
                                        result.inRange.map { $0 ? " in range" : " outside range" } ?? "",
                                        result.nearbyObservations.map { " nearby \($0)" } ?? ""))
                }
                let clear = PhotoIdentification.isClearMatch(results)
                if expected == nil { negatives += 1; if !clear { negativesHidden += 1 } }
                else if !clear { hidden += 1; if ids.first == expected { hiddenRight += 1 } }
                let visualRank = visual.firstIndex { $0.taxonID == expected }.map { "\($0 + 1)" } ?? ">5"
                log("\(name): embed \(seconds(embedTime)), match \(seconds(matchTime)), identify \(seconds(totalTime)), visual rank \(visualRank), memory \(memory())\n" + lines.joined(separator: "\n"))
            } catch {
                log("\(name): error \(error)")
            }
        }
        let n = files.count
        log("done: ranked top-1 \(top1)/\(n), top-5 \(top5)/\(n); visual only top-1 \(visualTop1)/\(n), top-5 \(visualTop5)/\(n); memory \(memory())")
        log("no clear match: \(negativesHidden)/\(negatives) photos without an animal or plant, \(hidden) others (\(hiddenRight) of them right)")
    }

    /// Physical footprint (what jetsam counts) and what is still available.
    private static func memory() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let footprint = status == KERN_SUCCESS ? Int(info.phys_footprint) / 1_048_576 : -1
        return "\(footprint) MB used, \(os_proc_available_memory() / 1_048_576) MB available"
    }
}
