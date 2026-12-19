import Foundation

/// The full text of an animal's Wikipedia article, split into sections.
struct WikipediaArticle: Sendable, Hashable, Codable {
    struct Section: Sendable, Hashable, Codable, Identifiable {
        /// Nil for the introduction before the first heading.
        let title: String?
        /// 1 for the introduction, 2 for "== Heading ==", 3 for "=== Subheading ===" …
        let level: Int
        let text: String

        var id: String { "\(level)|\(title ?? "")|\(text.prefix(40))" }
    }

    let language: String
    let title: String
    let sections: [Section]

    var url: URL? {
        let path = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return URL(string: "https://\(language).wikipedia.org/wiki/\(path)")
    }

    /// The introduction (text before the first heading).
    var lead: String? {
        sections.first { $0.title == nil }.map(\.text).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether there is more than the introduction.
    var hasSections: Bool { sections.contains { $0.title != nil } }
}

/// Loads full Wikipedia articles as plain text (in the user's language when the article
/// exists in it, else English) and saves them on the device, so they are there offline.
/// The article titles come from the catalog (`taxon_wiki`, built from Wikidata), so the
/// right article is opened in every language; the iNaturalist link is the fallback.
actor WikipediaService {
    static let shared = WikipediaService()

    private let session: URLSession
    /// The open catalogs (animals, and plants once opened); taxon ids don't overlap.
    private var databases: [AnimalDatabase] = []
    private var memory: [Int: WikipediaArticle] = [:]
    /// Taxa known to have no article, so they are not asked for again in this session.
    private var missing: Set<Int> = []
    private var running: [Int: Task<WikipediaArticle?, Never>] = [:]

    init(session: URLSession = .shared) {
        self.session = session
    }

    func addDatabase(_ database: AnimalDatabase) {
        databases.append(database)
    }

    /// The saved article, without going online.
    func savedArticle(for taxonID: Int) -> WikipediaArticle? {
        if let article = memory[taxonID] { return article }
        let article = OfflineCache.article(taxonID: taxonID, language: ContentLanguage.preferred)
        memory[taxonID] = article
        return article
    }

    /// The article for a taxon: from memory, the device, or Wikipedia (then saved).
    /// `fallbackURL` is iNaturalist's Wikipedia link, used when the catalog has no title.
    func article(for taxonID: Int, fallbackURL: URL?) async -> WikipediaArticle? {
        if let saved = savedArticle(for: taxonID) { return saved }
        if missing.contains(taxonID) || OfflineCache.isArticleMissing(taxonID: taxonID, language: ContentLanguage.preferred) {
            return nil
        }
        if let task = running[taxonID] { return await task.value }
        let task = Task { await download(taxonID: taxonID, fallbackURL: fallbackURL) }
        running[taxonID] = task
        let article = await task.value
        running[taxonID] = nil
        return article
    }

    /// For the offline download: true if the article is saved now (or there is none).
    func save(taxonID: Int, fallbackURL: URL?) async -> Bool {
        let language = ContentLanguage.preferred
        if OfflineCache.isArticleMissing(taxonID: taxonID, language: language) { return true }
        if let article = await article(for: taxonID, fallbackURL: fallbackURL) {
            return OfflineCache.hasArticle(taxonID: taxonID, language: language)
                || OfflineCache.storeArticle(article, taxonID: taxonID, language: language)
        }
        guard missing.contains(taxonID) else { return false }
        return OfflineCache.storeArticleMissing(taxonID: taxonID, language: language)
    }

    func clearMemory() {
        memory.removeAll()
        missing.removeAll()
    }

    // MARK: Loading

    private func download(taxonID: Int, fallbackURL: URL?) async -> WikipediaArticle? {
        let language = ContentLanguage.preferred
        guard !databases.isEmpty else { return nil }
        var titles: [String: String] = [:]
        for database in databases where titles.isEmpty {
            titles = (try? await database.wikipediaTitles(for: taxonID)) ?? [:]
        }
        var candidates: [(language: String, title: String)] = []
        if let title = titles[language] { candidates.append((language, title)) }
        if language != "en", let title = titles["en"] { candidates.append(("en", title)) }
        if candidates.isEmpty, let fallback = Self.page(from: fallbackURL) { candidates.append(fallback) }
        guard !candidates.isEmpty else {
            missing.insert(taxonID)
            return nil
        }
        for candidate in candidates {
            switch await fetch(title: candidate.title, language: candidate.language) {
            case .found(let article):
                memory[taxonID] = article
                OfflineCache.storeArticle(article, taxonID: taxonID, language: language)
                return article
            case .notFound:
                continue
            case .failed:
                return nil // offline or a server error: try again next time
            }
        }
        missing.insert(taxonID)
        return nil
    }

    /// "https://en.wikipedia.org/wiki/Ursus arctos" → ("en", "Ursus arctos").
    private static func page(from url: URL?) -> (language: String, title: String)? {
        guard let url, let host = url.host(), host.hasSuffix(".wikipedia.org"),
              let language = host.split(separator: ".").first else { return nil }
        let title = url.lastPathComponent.replacingOccurrences(of: "_", with: " ")
        guard !title.isEmpty, title != "/" else { return nil }
        return (String(language), title)
    }

    private enum FetchResult {
        case found(WikipediaArticle)
        case notFound
        case failed
    }

    private func fetch(title: String, language: String) async -> FetchResult {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(language).wikipedia.org"
        components.path = "/w/api.php"
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "prop", value: "extracts"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "exsectionformat", value: "wiki"),
            URLQueryItem(name: "redirects", value: "1"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"),
            URLQueryItem(name: "titles", value: title),
        ]
        guard let url = components.url else { return .notFound }
        var request = URLRequest(url: url)
        request.setValue("AnimalGuide/1.0 (iOS; offline field guide)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return .failed }
            let decoded = try JSONDecoder().decode(ExtractResponse.self, from: data)
            guard let page = decoded.query?.pages.first else { return .failed }
            guard page.missing != true, let extract = page.extract, !extract.isEmpty else { return .notFound }
            let sections = Self.sections(from: extract, language: language)
            guard !sections.isEmpty else { return .notFound }
            return .found(WikipediaArticle(language: language, title: page.title ?? title, sections: sections))
        } catch {
            return .failed
        }
    }

    // MARK: Parsing

    /// Splits the plain text at "== Heading ==" lines, dropping references, links and
    /// other lists that make no sense without the web page.
    static func sections(from extract: String, language: String) -> [WikipediaArticle.Section] {
        var sections: [WikipediaArticle.Section] = []
        var title: String?
        var level = 1
        var lines: [Substring] = []
        /// While inside a dropped section: its level (its subsections are dropped too).
        var skippingLevel: Int?

        func flush() {
            guard skippingLevel == nil else { return }
            let text = lines.joined(separator: "\n")
                .replacing(/\n{3,}/, with: "\n\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            sections.append(.init(title: title, level: level, text: text))
        }

        for line in extract.split(separator: "\n", omittingEmptySubsequences: false) {
            if let match = line.wholeMatch(of: /\s*(={2,6})\s*(.+?)\s*\1\s*/) {
                flush()
                let newLevel = match.output.1.count
                let heading = String(match.output.2)
                if let skipping = skippingLevel, newLevel > skipping {
                    // still inside the dropped section
                } else {
                    skippingLevel = droppedHeadings.contains(heading.lowercased()) ? newLevel : nil
                }
                title = heading
                level = newLevel
                lines = []
            } else {
                lines.append(line)
            }
        }
        flush()

        // Keep headings without text only when a subsection follows ("Behaviour" → "Diet").
        return sections.enumerated().compactMap { index, section in
            if !section.text.isEmpty { return section }
            guard section.title != nil, index + 1 < sections.count,
                  sections[index + 1].level > section.level else { return nil }
            return section
        }
    }

    private static let droppedHeadings: Set<String> = [
        // en
        "references", "external links", "see also", "further reading", "notes", "bibliography", "sources",
        "citations", "footnotes", "literature", "gallery", "notes and references", "cited sources",
        // de
        "einzelnachweise", "weblinks", "literatur", "siehe auch", "anmerkungen", "quellen", "belege",
        // fr
        "références", "liens externes", "voir aussi", "notes et références", "bibliographie", "annexes",
        "articles connexes",
        // es
        "referencias", "enlaces externos", "véase también", "bibliografía", "notas",
        // it
        "note", "bibliografia", "voci correlate", "collegamenti esterni", "altri progetti",
        // nl
        "externe links", "zie ook", "bronnen", "referenties", "bronvermelding",
        // pt
        "referências", "ligações externas", "ver também", "notas e referências",
    ]
}

private struct ExtractResponse: Decodable {
    struct Query: Decodable {
        let pages: [Page]
    }

    struct Page: Decodable {
        let title: String?
        let missing: Bool?
        let extract: String?
    }

    let query: Query?
}
