import SwiftUI

struct AnimalRow: View {
    let animal: Animal
    let isSeen: Bool
    /// Show the group label (only useful in lists mixing several groups).
    var showsGroup = true
    var isEndemic = false
    /// The user's tags on this animal.
    var tags: [AnimalTag] = []
    /// When set, the trailing check mark is a button that toggles "seen".
    var onToggleSeen: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            TaxonPhotoView(taxonID: animal.id, group: animal.group, style: .thumbnail)
                .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text(animal.displayName)
                    .font(.headline)
                    .lineLimit(2)
                if animal.hasCommonName {
                    Text(animal.scientificName)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showsGroup || isEndemic {
                    HStack(spacing: 6) {
                        if showsGroup {
                            CompactLabel(animal.group.title, systemImage: animal.group.symbol)
                                .foregroundStyle(animal.group.color)
                        }
                        if isEndemic {
                            EndemicBadge()
                        }
                    }
                    .font(.caption)
                }
                TagBadges(tags: tags)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            seenIndicator
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isSeen ? Text("Seen") : Text(""))
        .accessibilityActions {
            if let onToggleSeen {
                Button(isSeen ? "Unmark Seen" : "Mark Seen", action: onToggleSeen)
            }
        }
    }

    @ViewBuilder
    private var seenIndicator: some View {
        if let onToggleSeen {
            Button(action: onToggleSeen) {
                Image(systemName: isSeen ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSeen ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minHeight: 44) // tall tap target without extra horizontal space
                    // Widen the tappable area beyond the icon without adding visible padding.
                    .contentShape(.rect.inset(by: -8))
            }
            .buttonStyle(.borderless) // tapping the circle must not open the detail page
            .sensoryFeedback(.success, trigger: isSeen) { _, seen in seen }
            .accessibilityHidden(true) // exposed as an accessibility action on the row
        } else if isSeen {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
        }
    }
}

/// A full-width photo card for an animal, so it can be recognised at a glance.
struct AnimalCard: View {
    let animal: Animal
    let isSeen: Bool
    var showsGroup = true
    var isEndemic = false
    var tags: [AnimalTag] = []
    var onToggleSeen: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TaxonPhotoView(taxonID: animal.id, group: animal.group, style: .card)
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay(alignment: .topTrailing) { seenIndicator }

            VStack(alignment: .leading, spacing: 4) {
                Text(animal.displayName)
                    .font(.title3.bold())
                    .lineLimit(2)
                if animal.hasCommonName {
                    Text(animal.scientificName)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showsGroup || isEndemic {
                    HStack(spacing: 6) {
                        if showsGroup {
                            CompactLabel(animal.group.title, systemImage: animal.group.symbol)
                                .foregroundStyle(animal.group.color)
                        }
                        if isEndemic {
                            EndemicBadge()
                        }
                    }
                    .font(.caption)
                }
                TagBadges(tags: tags)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityValue(isSeen ? Text("Seen") : Text(""))
        .accessibilityActions {
            if let onToggleSeen {
                Button(isSeen ? "Unmark Seen" : "Mark Seen", action: onToggleSeen)
            }
        }
    }

    @ViewBuilder
    private var seenIndicator: some View {
        let icon = Image(systemName: isSeen ? "checkmark.circle.fill" : "circle")
            .font(.title)
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.white, isSeen ? AnyShapeStyle(.green) : AnyShapeStyle(.clear))
            .shadow(color: .black.opacity(0.4), radius: 3)
            .contentTransition(.symbolEffect(.replace))
            .padding(10)
        if let onToggleSeen {
            Button(action: onToggleSeen) {
                icon.contentShape(.rect)
            }
            .buttonStyle(.borderless) // tapping the circle must not open the detail page
            .sensoryFeedback(.success, trigger: isSeen) { _, seen in seen }
            .accessibilityHidden(true) // exposed as an accessibility action on the card
        } else if isSeen {
            icon
        }
    }
}

extension View {
    /// Swipe and context-menu actions on an animal row to mark it seen or unmark it.
    func seenActions(for animal: Animal, isSeen: Bool, toggle: @escaping () -> Void) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: true) {
            SeenToggleButton(isSeen: isSeen, action: toggle)
        }
        .contextMenu {
            SeenToggleButton(isSeen: isSeen, action: toggle)
            WishlistToggleButton(animal: animal)
            Link(destination: animal.iNaturalistURL) {
                Label("Open in iNaturalist", systemImage: "safari")
            }
        }
    }
}

private struct SeenToggleButton: View {
    let isSeen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isSeen {
                Label("Unmark Seen", systemImage: "eye.slash")
            } else {
                Label("Mark Seen", systemImage: "checkmark.circle")
            }
        }
        .tint(isSeen ? .gray : .green)
    }
}

/// The user's tags on an animal as small capsules, for list rows.
struct TagBadges: View {
    let tags: [AnimalTag]

    var body: some View {
        if !tags.isEmpty {
            FlowLayout(spacing: 4) {
                ForEach(tags) { tag in
                    CompactLabel(tag.name, systemImage: tag.symbol, spacing: 3)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tag.color.color)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tag.color.color.opacity(0.15), in: .capsule)
                }
            }
            .padding(.top, 1)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Small capsule marking an animal endemic to the selected region.
struct EndemicBadge: View {
    var text = String(localized: "Endemic")
    var font: Font = .caption2.weight(.semibold)

    var body: some View {
        CompactLabel(text, systemImage: "star.fill")
            .font(font)
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange.opacity(0.15), in: .capsule)
    }
}

/// Icon and title with tight spacing. Inside list rows a `Label` reserves a
/// wide, fixed icon column, which leaves a big gap before small titles.
struct CompactLabel: View {
    let title: Text
    let systemImage: String
    var spacing: CGFloat = 4

    init(_ title: String, systemImage: String, spacing: CGFloat = 4) {
        self.title = Text(title)
        self.systemImage = systemImage
        self.spacing = spacing
    }

    init(_ title: Text, systemImage: String, spacing: CGFloat = 4) {
        self.title = title
        self.systemImage = systemImage
        self.spacing = spacing
    }

    var body: some View {
        HStack(spacing: spacing) {
            Image(systemName: systemImage)
                .imageScale(.small)
            title
        }
        .accessibilityElement(children: .combine)
    }
}

/// Loads the iNaturalist default photo for a taxon, with a group symbol as placeholder.
struct TaxonPhotoView: View {
    enum Style { case thumbnail, card, hero }

    let taxonID: Int
    let group: AnimalGroup
    var style: Style = .thumbnail

    @State private var image: UIImage?
    @State private var imageTaxonID: Int?

    var body: some View {
        // The rectangle defines the size; the photo only fills it. A scaledToFill
        // image must never take part in layout, or it widens its container.
        Rectangle()
            .fill(group.color.gradient.opacity(0.25))
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .transition(.opacity)
                } else {
                    Image(systemName: group.symbol)
                        .font(style == .thumbnail ? .title2 : .system(size: style == .card ? 48 : 64))
                        .foregroundStyle(group.color)
                }
            }
            .clipShape(.rect(cornerRadius: style == .thumbnail ? 12 : 0))
            .contentShape(.rect)
        .task(id: taxonID) {
            // `.task` runs again whenever a list row scrolls back into view: keep the photo.
            guard image == nil || imageTaxonID != taxonID else { return }
            image = nil
            let media = await TaxonMediaService.shared.media(for: taxonID)
            let url = style == .thumbnail ? (media?.thumbnailURL ?? media?.photoURL)
                                          : (media?.photoURL ?? media?.thumbnailURL)
            guard let url else { return }
            imageTaxonID = taxonID
            if let cached = PhotoLoader.cachedImage(for: url) {
                image = cached
                return
            }
            let loaded = await PhotoLoader.image(for: url)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { image = loaded }
        }
    }
}
