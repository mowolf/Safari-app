import Foundation

/// Languages spoken in a country, from the locales iOS knows ("th_TH" → Thai in Thailand,
/// "sw_KE" → Swahili in Kenya), as the catalog's name codes ("th", "zh-Hans").
enum LocalLanguages {
    private static let byRegion: [String: [String]] = {
        var result: [String: [String]] = [:]
        for identifier in Locale.availableIdentifiers.sorted() {
            let locale = Locale(identifier: identifier)
            guard let region = locale.region?.identifier,
                  var code = locale.language.languageCode?.identifier else { continue }
            if code == "zh" {
                // Chinese names are stored by script.
                guard let script = locale.language.script?.identifier else { continue }
                code = "zh-\(script)"
            }
            if !(result[region]?.contains(code) ?? false) {
                result[region, default: []].append(code)
            }
        }
        return result
    }()

    /// Codes in the order iOS lists the locales, without repeats across countries.
    static func spoken(in countryCodes: [String]) -> [String] {
        var seen: Set<String> = []
        return countryCodes.flatMap { byRegion[$0.uppercased()] ?? [] }.filter { seen.insert($0).inserted }
    }
}
