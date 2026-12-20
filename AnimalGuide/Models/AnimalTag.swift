import SwiftUI
import SwiftData

/// A user-defined group of animals, e.g. "Wishlist", "Big Five" or "Seen with Anna".
/// Any animal of the catalog can be tagged, seen or not. One wishlist tag always exists.
///
/// Synced through CloudKit: defaults for every attribute, optional relationships, no
/// unique constraints. `ModelContext.mergeDuplicateTags()` folds together the wishlists
/// (and memberships) that two devices created independently.
@Model
final class AnimalTag {
    var name: String = ""
    /// SF Symbol name (one of `TagSymbol.all`) or an emoji.
    var symbol: String = "tag.fill"
    /// Raw value of `TagColor`.
    var colorName: String = TagColor.blue.rawValue
    var isWishlist: Bool = false
    var createdAt: Date = Date.now
    @Relationship(deleteRule: .cascade, inverse: \TagMembership.tag)
    var memberships: [TagMembership]? = []

    init(name: String, symbol: String, color: TagColor, isWishlist: Bool = false) {
        self.name = name
        self.symbol = symbol
        self.colorName = color.rawValue
        self.isWishlist = isWishlist
        self.createdAt = .now
    }

    var color: TagColor {
        get { TagColor(rawValue: colorName) ?? .blue }
        set { colorName = newValue.rawValue }
    }

    var allMemberships: [TagMembership] { memberships ?? [] }

    /// Newest first.
    var sortedMemberships: [TagMembership] { allMemberships.sorted { $0.addedAt > $1.addedAt } }

    var taxonIDs: Set<Int> { Set(allMemberships.map(\.taxonID)) }

    func contains(_ taxonID: Int) -> Bool { allMemberships.contains { $0.taxonID == taxonID } }
}

/// An animal in a tag. Keeps the names so tag lists show without the catalog.
@Model
final class TagMembership {
    var taxonID: Int = 0
    var scientificName: String = ""
    var commonName: String?
    var groupRawValue: String = ""
    var addedAt: Date = Date.now
    var tag: AnimalTag?

    init(animal: Animal) {
        self.taxonID = animal.id
        self.scientificName = animal.scientificName
        self.commonName = animal.commonName
        self.groupRawValue = animal.group.rawValue
        self.addedAt = .now
    }

    init(taxonID: Int, scientificName: String, commonName: String?, groupRawValue: String, addedAt: Date) {
        self.taxonID = taxonID
        self.scientificName = scientificName
        self.commonName = commonName
        self.groupRawValue = groupRawValue
        self.addedAt = addedAt
    }

    var group: AnimalGroup { AnimalGroup(iconicGroup: groupRawValue) }
    var displayName: String { commonName ?? scientificName }
}

extension Sequence<AnimalTag> {
    /// The tags of each animal, the wishlist first and the others in the order they were made.
    func byTaxon() -> [Int: [AnimalTag]] {
        let sorted = self.sorted {
            $0.isWishlist != $1.isWishlist ? $0.isWishlist : $0.createdAt < $1.createdAt
        }
        var result: [Int: [AnimalTag]] = [:]
        for tag in sorted {
            for taxonID in tag.taxonIDs { result[taxonID, default: []].append(tag) }
        }
        return result
    }
}

enum TagColor: String, CaseIterable, Identifiable {
    case red, orange, yellow, green, mint, teal, blue, indigo, purple, pink, brown, gray

    var id: String { rawValue }

    var title: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .mint: String(localized: "Mint")
        case .teal: String(localized: "Teal")
        case .blue: String(localized: "Blue")
        case .indigo: String(localized: "Indigo")
        case .purple: String(localized: "Purple")
        case .pink: String(localized: "Pink")
        case .brown: String(localized: "Brown")
        case .gray: String(localized: "Grey")
        }
    }

    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .mint: .mint
        case .teal: .teal
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        case .gray: .gray
        }
    }
}

enum TagSymbol {
    static let all = [
        "star.fill", "heart.fill", "bookmark.fill", "tag.fill", "flag.fill", "camera.fill",
        "binoculars.fill", "pawprint.fill", "bird.fill", "fish.fill", "tortoise.fill", "ladybug.fill",
        "leaf.fill", "tree.fill", "mountain.2.fill", "mappin", "sun.max.fill", "moon.fill",
        "sparkles", "crown.fill", "trophy.fill", "graduationcap.fill", "person.2.fill", "airplane",
    ]
}

extension ModelContext {
    /// The wishlist tag, created on first use.
    @discardableResult
    func wishlist() -> AnimalTag {
        var descriptor = FetchDescriptor<AnimalTag>(predicate: #Predicate { $0.isWishlist },
                                                    sortBy: [SortDescriptor(\.createdAt)])
        descriptor.fetchLimit = 1
        if let existing = (try? fetch(descriptor))?.first { return existing }
        let tag = AnimalTag(name: String(localized: "Wishlist"), symbol: "star.fill", color: .yellow, isWishlist: true)
        insert(tag)
        try? save()
        return tag
    }

    /// Adds the animal to the tag, or removes it if it is already there.
    func toggle(_ animal: Animal, in tag: AnimalTag) {
        let existing = tag.allMemberships.filter { $0.taxonID == animal.id }
        if existing.isEmpty {
            let membership = TagMembership(animal: animal)
            insert(membership)
            membership.tag = tag
        } else {
            for membership in existing { delete(membership) }
        }
        try? save()
    }

    /// Folds wishlists created on several devices into the oldest one, and removes
    /// an animal listed twice in the same tag. Returns whether anything changed.
    @discardableResult
    func mergeDuplicateTags() -> Bool {
        guard let tags = try? fetch(FetchDescriptor<AnimalTag>(sortBy: [SortDescriptor(\.createdAt)])) else {
            return false
        }
        var changed = false
        let wishlists = tags.filter(\.isWishlist)
        if let keeper = wishlists.first, wishlists.count > 1 {
            // Move the memberships first and save, so the cascade on delete can't take them along.
            for duplicate in wishlists.dropFirst() {
                for membership in duplicate.allMemberships { membership.tag = keeper }
            }
            try? save()
            for duplicate in wishlists.dropFirst() { delete(duplicate) }
            changed = true
        }
        for tag in tags where !tag.isDeleted {
            var seen: Set<Int> = []
            for membership in tag.allMemberships.sorted(by: { $0.addedAt < $1.addedAt }) {
                if !seen.insert(membership.taxonID).inserted {
                    delete(membership)
                    changed = true
                }
            }
        }
        if changed { try? save() }
        return changed
    }
}

extension View {
    /// Makes sure the wishlist exists and merges tags that iCloud sync duplicated.
    func maintainsTags() -> some View {
        modifier(TagMaintenance())
    }
}

private struct TagMaintenance: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Query private var tags: [AnimalTag]
    @Query private var memberships: [TagMembership]

    private struct Trigger: Equatable {
        let wishlists: Int
        let tags: Int
        let memberships: Int
    }

    func body(content: Content) -> some View {
        content.task(id: Trigger(wishlists: tags.filter(\.isWishlist).count, tags: tags.count,
                                 memberships: memberships.count)) {
            // Give a sync burst a moment to settle before looking for duplicates.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            if !tags.contains(where: \.isWishlist) {
                modelContext.wishlist()
            } else {
                modelContext.mergeDuplicateTags()
            }
        }
    }
}
