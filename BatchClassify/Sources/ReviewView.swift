import SwiftUI

/// One photo at a time: accept the suggestion (→ or Return), pick another one (1–5), or skip
/// the photo (←).
struct ReviewView: View {
    let model: BatchModel
    @State private var image: NSImage?
    @State private var loadedURL: URL?

    private var item: BatchItem? { model.reviewQueue.first }

    var body: some View {
        if let item {
            HStack(spacing: 0) {
                photo(of: item)
                Divider()
                panel(for: item)
                    .frame(width: 320)
            }
            .task(id: item.id) { await load(item) }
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

    private func photo(of item: BatchItem) -> some View {
        ZStack {
            Color.black
            if let image, loadedURL == item.url {
                Image(nsImage: image).resizable().scaledToFit()
            } else if let thumbnail = item.thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().blur(radius: 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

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

            Spacer()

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
            Text("→ or Return accepts, ← skips, 1–5 picks a suggestion.")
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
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
        .padding(8)
        .contentShape(.rect)
        .background(isChosen ? Color.accentColor.opacity(0.18) : Color.clear, in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(isChosen ? Color.accentColor : Color.secondary.opacity(0.25))
        }
    }
}
