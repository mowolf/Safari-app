import SwiftUI

struct AnimalRow: View {
    let animal: Animal
    let isSeen: Bool

    var body: some View {
        HStack(spacing: 12) {
            TaxonPhotoView(taxonID: animal.id, group: animal.group, style: .thumbnail)
                .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 2) {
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
                Label(animal.group.title, systemImage: animal.group.symbol)
                    .font(.caption)
                    .foregroundStyle(animal.group.color)
                    .labelStyle(.titleAndIcon)
            }

            Spacer(minLength: 0)

            if isSeen {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                    .accessibilityLabel("Seen")
            }
        }
        .padding(.vertical, 2)
    }
}

/// Loads the iNaturalist default photo for a taxon, with a group symbol as placeholder.
struct TaxonPhotoView: View {
    enum Style { case thumbnail, hero }

    let taxonID: Int
    let group: AnimalGroup
    var style: Style = .thumbnail

    @State private var media: TaxonMedia?

    private var url: URL? {
        style == .thumbnail ? (media?.thumbnailURL ?? media?.photoURL) : (media?.photoURL ?? media?.thumbnailURL)
    }

    var body: some View {
        // The rectangle defines the size; the photo only fills it. A scaledToFill
        // image must never take part in layout, or it widens its container.
        Rectangle()
            .fill(group.color.gradient.opacity(0.25))
            .overlay {
                AsyncImage(url: url, transaction: Transaction(animation: .easeIn(duration: 0.2))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: group.symbol)
                            .font(style == .thumbnail ? .title2 : .system(size: 64))
                            .foregroundStyle(group.color)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: style == .thumbnail ? 12 : 0))
            .contentShape(.rect)
        .task(id: taxonID) {
            media = await TaxonMediaService.shared.media(for: taxonID)
        }
    }
}
