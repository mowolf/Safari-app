import SwiftUI

// Comparing a photo with a species' iNaturalist photos, like the app's "Compare with Photo"
// (`PhotoCompareView`): the same photos through the shared `TaxonMediaService`.

extension TaxonPhoto {
    /// iNaturalist serves each photo in several sizes; the lists keep the medium one.
    var largeURL: URL {
        guard url.lastPathComponent.hasPrefix("medium.") else { return url }
        return url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent.replacingOccurrences(of: "medium.", with: "large."))
    }

    /// The photographer and licence, without iNaturalist's ", uploaded by …".
    var credit: String? {
        guard let attribution else { return nil }
        let credit = attribution.replacing(/,?\s*uploaded by .*$/.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespaces)
        return credit.isEmpty ? nil : credit
    }
}

extension TaxonMedia {
    /// The species' photos, the default one first.
    var galleryPhotos: [TaxonPhoto] {
        if let photos, !photos.isEmpty { return photos }
        return photoURL.map { [TaxonPhoto(url: $0, attribution: photoAttribution)] } ?? []
    }
}

/// An image that zooms with a pinch on the trackpad or a double-click, pans by dragging once
/// zoomed, and fits again on another double-click.
struct ZoomableImage: View {
    let image: Image

    @State private var scale: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var drag: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            image
                .resizable()
                .scaledToFit()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(scale * pinch)
                .offset(x: offset.width + drag.width, y: offset.height + drag.height)
                .contentShape(.rect)
                .gesture(
                    MagnifyGesture()
                        .onChanged { pinch = $0.magnification }
                        .onEnded { _ in
                            scale = min(max(scale * pinch, 1), 8)
                            pinch = 1
                            if scale == 1 { offset = .zero }
                        }
                        .simultaneously(with: DragGesture()
                            .onChanged { if scale > 1 { drag = $0.translation } }
                            .onEnded { _ in
                                offset.width += drag.width
                                offset.height += drag.height
                                drag = .zero
                            })
                )
                .onTapGesture(count: 2) {
                    withAnimation(.snappy) {
                        if scale > 1 {
                            scale = 1
                            offset = .zero
                        } else {
                            scale = 2.5
                        }
                    }
                }
        }
        .clipped()
    }
}

/// The photos of one species, paged with the arrows on them or [ and ].
struct SpeciesPhotos: View {
    let taxonID: Int

    @State private var photos: [TaxonPhoto] = []
    @State private var didLoad = false
    @State private var selection = 0

    var body: some View {
        ZStack {
            Color.black
            if photos.indices.contains(selection) {
                let photo = photos[selection]
                AsyncImage(url: photo.largeURL) { phase in
                    if let image = phase.image {
                        ZoomableImage(image: image)
                    } else if phase.error != nil {
                        // Not every photo has a large size.
                        AsyncImage(url: photo.url) { image in
                            ZoomableImage(image: image)
                        } placeholder: {
                            ProgressView()
                        }
                    } else {
                        ProgressView()
                    }
                }
                .id(photo.url)
                .overlay(alignment: .bottom) {
                    if let credit = photo.credit {
                        Text(credit)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.85))
                            .shadow(radius: 2)
                            .padding(6)
                            .allowsHitTesting(false)
                    }
                }
            } else if didLoad {
                ContentUnavailableView("No Photos", systemImage: "photo",
                                       description: Text("iNaturalist has no photos of this species, or the Mac is offline."))
            } else {
                ProgressView()
            }
        }
        .overlay(alignment: .topLeading) {
            if photos.count > 1 {
                PhotoCaption(text: "\(selection + 1) of \(photos.count)")
            }
        }
        .overlay {
            if photos.count > 1 {
                HStack {
                    pageButton("Previous Photo", systemImage: "chevron.left", to: selection - 1)
                        .keyboardShortcut("[", modifiers: [])
                    Spacer()
                    pageButton("Next Photo", systemImage: "chevron.right", to: selection + 1)
                        .keyboardShortcut("]", modifiers: [])
                }
                .padding(8)
            }
        }
        .task(id: taxonID) {
            selection = 0
            didLoad = false
            photos = await TaxonMediaService.shared.media(for: taxonID)?.galleryPhotos ?? []
            // More photos when online; the first one stays.
            let gallery = await TaxonMediaService.shared.gallery(for: taxonID)
            guard !Task.isCancelled else { return }
            if gallery.count > photos.count {
                let first = photos.first
                photos = (first.map { [$0] } ?? []) + gallery.filter { $0.url != first?.url }
            }
            didLoad = true
        }
    }

    private func pageButton(_ title: String, systemImage: String, to target: Int) -> some View {
        Button(title, systemImage: systemImage) { selection = target }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(8)
            .background(.black.opacity(0.45), in: .circle)
            .disabled(!photos.indices.contains(target))
            .opacity(photos.indices.contains(target) ? 1 : 0.3)
            .help(title)
    }
}

/// The species' default photo, small and square, for the list of suggestions.
struct SpeciesThumbnail: View {
    let taxonID: Int
    @State private var url: URL?

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Rectangle().fill(.quaternary)
        }
        .frame(width: 44, height: 44)
        .clipShape(.rect(cornerRadius: 5))
        .task(id: taxonID) {
            let media = await TaxonMediaService.shared.media(for: taxonID)
            url = media?.thumbnailURL ?? media?.photoURL
        }
    }
}

struct PhotoCaption: View {
    let text: String

    init(text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: .capsule)
            .padding(8)
            .allowsHitTesting(false)
    }
}
