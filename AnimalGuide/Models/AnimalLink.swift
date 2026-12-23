import Foundation

/// Shared links resolve by iNaturalist taxon ID using the bundled catalog.
struct AnimalLink: Hashable, Identifiable {
    /// The GitHub Pages site deployed from `web/`.
    static let host = "mowolf.github.io"
    static let path = "/Safari-app/animal/"
    let taxonID: Int

    var id: Int { taxonID }

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let rawID: String
        switch (parts.scheme?.lowercased(), parts.host?.lowercased()) {
        case ("https", Self.host):
            guard parts.path == Self.path else { return nil }
            let ids = (parts.queryItems ?? []).filter { $0.name == "id" }
            guard ids.count == 1, let value = ids.first?.value else { return nil }
            rawID = value
        case ("animalguide", "animal"):
            guard parts.path.hasPrefix("/") else { return nil }
            rawID = String(parts.path.dropFirst())
        default:
            return nil
        }
        guard rawID.utf8.count <= 10, rawID.utf8.allSatisfy({ (48...57).contains($0) }),
              let id = Int(rawID), id > 0 else { return nil }
        taxonID = id
    }

    static func shareURL(for animal: Animal) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = path
        parts.queryItems = [
            URLQueryItem(name: "id", value: String(animal.id)),
            URLQueryItem(name: "name", value: animal.displayName)
        ]
        return parts.url
    }
}
