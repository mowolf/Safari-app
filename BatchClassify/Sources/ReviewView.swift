import SwiftUI

/// One photo at a time, compared with the photos of the chosen suggestion (as in the app's
/// "Compare with Photo"). → or Return accepts it, ← skips the photo; ↑ ↓ or 1–5 choose another
/// suggestion, [ and ] page through its photos.
struct ReviewView: View {
    let model: BatchModel
    @State private var image: NSImage?
    @State private var loadedURL: URL?

    private var item: BatchItem? { model.reviewQueue.first }

    var body: some View {
        if let item {
            HStack(spacing: 0) {
                comparison(of: item)
                Divider()
                panel(for: item)
                    .frame(width: 340)
            }
            .task(id: item.id) { await load(item) }
            .task(id: item.id) {
                // One iNaturalist request for all suggestions, so the thumbnails come at once.
                for candidate in item.candidates {
                    Task { _ = await TaxonMediaService.shared.media(for: candidate.taxonID) }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Nothing to Review", systemImage: "checkmark.circle")
            } description: {
                Text(model.isRunning
                     ? "Photos show up here once they are identified."
                     : "Photos whose suggestions are uncertain, or every photo in the Review mode, show up here.")
            }
        }
    }

    // MARK: Comparison

    /// The photo and the chosen species' photos: side by side in a wide window, else stacked.
    private func comparison(of item: BatchItem) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let layout = geometry.size.width > geometry.size.height * 1.2
                    ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
                layout {
                    ownPhoto(of: item)
                        .overlay(alignment: .topLeading) { PhotoCaption(text: "Your Photo") }
                    if let candidate = item.selected {
                        SpeciesPhotos(taxonID: candidate.taxonID)
                    }
                }
            }
            nameBar(for: item)
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
    }

    private func ownPhoto(of item: BatchItem) -> some View {
        ZStack {
            Color.black
            if let image, loadedURL == item.url {
                ZoomableImage(image: Image(nsImage: image))
            } else if let thumbnail = item.thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().blur(radius: 4)
            }
        }
        .id(item.id) // zoom starts again with each photo
    }

    private func nameBar(for item: BatchItem) -> some View {
        HStack(spacing: 12) {
            stepButton("Previous Suggestion", systemImage: "chevron.up", item: item, to: item.chosen - 1)
                .keyboardShortcut(.upArrow, modifiers: [])
            VStack(spacing: 2) {
                if let candidate = item.selected {
                    Text(candidate.commonName ?? candidate.scientificName)
                        .font(.headline)
                    if candidate.commonName != nil {
                        Text(candidate.scientificName).font(.caption).italic().foregroundStyle(.secondary)
                    }
                    Text("Suggestion \(item.chosen + 1) of \(item.candidates.count) · \(candidate.probability.formatted(.percent.precision(.fractionLength(0))))")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            stepButton("Next Suggestion", systemImage: "chevron.down", item: item, to: item.chosen + 1)
                .keyboardShortcut(.downArrow, modifiers: [])
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func stepButton(_ title: String, systemImage: String, item: BatchItem, to target: Int) -> some View {
        Button(title, systemImage: systemImage) { item.chosen = target }
            .labelStyle(.iconOnly)
            .controlSize(.large)
            .disabled(!item.candidates.indices.contains(target))
            .help(title)
    }

    // MARK: Panel

    private func panel(for item: BatchItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Group {
                    if let date = item.info?.date {
                        Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                    }
                    Label(item.info?.point?.formatted ?? "No position", systemImage: "location")
                    if let title = item.info?.title {
                        Label(title, systemImage: "text.quote").lineLimit(2)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                Text("\(model.reviewQueue.count) left to review")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if !item.isClearMatch {
                Label("No clear match: the photo may not show a species the app knows.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(item.candidates.enumerated()), id: \.element.id) { index, candidate in
                        Button {
                            item.chosen = index
                        } label: {
                            CandidateRow(candidate: candidate, number: index + 1, isChosen: item.chosen == index)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                    }
                }
            }

            HStack {
                Button {
                    model.skip(item)
                } label: {
                    Label("Skip", systemImage: "xmark").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .controlSize(.large)

                Button {
                    model.accept(item)
                } label: {
                    Label("Accept", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(item.selected == nil)
                // → accepts too, like Return.
                .background {
                    Button("") { model.accept(item) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(item.selected == nil)
                        .opacity(0)
                }
            }
            Text("→ or Return accepts, ← skips. ↑ ↓ or 1–5 choose a suggestion, [ ] page through its photos. Pinch or double-click a photo to zoom.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding()
    }

    private func load(_ item: BatchItem) async {
        let url = item.url
        let loaded = await Task.detached(priority: .userInitiated) {
            PhotoMetadata.image(of: url, maxPixels: 2400).map { NSImage(cgImage: $0, size: .zero) }
        }.value
        guard !Task.isCancelled else { return }
        image = loaded
        loadedURL = url
    }
}

struct CandidateRow: View {
    let candidate: Candidate
    let number: Int
    let isChosen: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            SpeciesThumbnail(taxonID: candidate.taxonID)
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.commonName ?? candidate.scientificName).fontWeight(isChosen ? .semibold : .regular)
                if candidate.commonName != nil {
                    Text(candidate.scientificName).italic().font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(candidate.probability, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(6)
        .contentShape(.rect)
        .background(isChosen ? Color.accentColor.opacity(0.18) : Color.clear, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(isChosen ? Color.accentColor : Color.secondary.opacity(0.25))
        }
    }
}
