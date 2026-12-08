import AVFAudio
import Observation
import SwiftUI

/// Shown only when the animal has at least one playable recording: the first two right away,
/// the rest after expanding.
struct AnimalSoundsSection: View {
    let taxonID: Int
    @Binding var list: TaxonSoundList?

    /// Recordings shown before the section is expanded.
    private static let previewCount = 2
    /// Recordings added each time "Show More" is tapped once expanded.
    private static let pageSize = 8

    @State private var isExpanded = false
    @State private var visibleCount = Self.pageSize
    @State private var isLoading = false
    @State private var loadFailed = false
    private let playback = SoundPlayback.shared

    var body: some View {
        let sounds = list?.sounds.filter(\.isAllowed) ?? []
        let hasMorePages = list?.nextCursor != nil
        VStack(alignment: .leading, spacing: 12) {
            Label("Animal Sounds", systemImage: "waveform")
                .font(.title2.bold())
            ForEach(sounds.prefix(isExpanded ? visibleCount : Self.previewCount)) { sound in
                recordingRow(sound)
            }
            if playback.failedTaxonID == taxonID {
                Text("This recording couldn’t be played.").foregroundStyle(.secondary)
            }
            footer(sounds: sounds, hasMorePages: hasMorePages)
        }
        .font(.subheadline)
        .animation(.default, value: sounds.count)
        .animation(.default, value: isExpanded)
        .onChange(of: isExpanded) { _, expanded in
            guard !expanded else { return }
            // Stop a recording that is about to be hidden.
            let shown = Set(sounds.prefix(Self.previewCount).map(\.id))
            if let active = playback.activeSoundID, !shown.contains(active) {
                playback.stop(for: taxonID)
            }
        }
        .onDisappear { playback.stop(for: taxonID) }
    }

    @ViewBuilder
    private func footer(sounds: [TaxonSound], hasMorePages: Bool) -> some View {
        if !isExpanded {
            if sounds.count > Self.previewCount || hasMorePages {
                Button {
                    isExpanded = true
                } label: {
                    if hasMorePages {
                        Text("Show More Sounds")
                    } else {
                        Text("Show \(sounds.count - Self.previewCount) More Sounds")
                    }
                }
            }
        } else {
            if isLoading {
                ProgressView()
            } else if loadFailed {
                Text("Couldn’t load sounds.").foregroundStyle(.secondary)
                Button("Try Again") { Task { await loadMore() } }
            } else if sounds.count > visibleCount || hasMorePages {
                Button("Show More Sounds") {
                    if sounds.count > visibleCount {
                        visibleCount += Self.pageSize
                    } else {
                        Task { await loadMore() }
                    }
                }
            }
            Button("Show Fewer Sounds") {
                isExpanded = false
                visibleCount = Self.pageSize
            }
        }
    }

    private func recordingRow(_ sound: TaxonSound) -> some View {
        let isActive = playback.activeSoundID == sound.id && playback.activeTaxonID == taxonID
        return HStack(spacing: 12) {
            Button {
                playback.toggle(sound, taxonID: taxonID)
            } label: {
                Group {
                    if isActive && !playback.isPlaying {
                        ProgressView()
                    } else {
                        Image(systemName: isActive ? "stop.circle.fill" : "play.circle.fill")
                            .font(.title)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel(isActive ? Text("Stop Recording") : Text("Play Recording"))

            VStack(alignment: .leading, spacing: 3) {
                Text(sound.attribution)
                Link("Open in iNaturalist", destination: sound.observationURL)
                    .font(.caption)
            }
        }
    }

    /// Reads the next page of recordings from iNaturalist.
    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        loadFailed = false
        defer { isLoading = false }
        do {
            let loaded = try await TaxonSoundService.shared.sounds(for: taxonID, loadMore: true)
            try Task.checkCancellation()
            list = loaded
            visibleCount += Self.pageSize
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }
}

/// One active recording across all animal pages, including the swipeable pager.
@MainActor
@Observable
private final class SoundPlayback {
    static let shared = SoundPlayback()

    private(set) var activeSoundID: Int?
    private(set) var activeTaxonID: Int?
    private(set) var failedTaxonID: Int?
    private(set) var isPlaying = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var sessionIsActive = false

    func toggle(_ sound: TaxonSound, taxonID: Int) {
        let wasActive = activeSoundID == sound.id && activeTaxonID == taxonID
        stop()
        failedTaxonID = nil
        guard !wasActive else { return }
        activeSoundID = sound.id
        activeTaxonID = taxonID
        task = Task {
            do {
                let url = try await SoundLoader.file(for: sound)
                try Task.checkCancellation()
                let audio = try AVAudioPlayer(contentsOf: url)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, options: .mixWithOthers)
                try session.setActive(true)
                sessionIsActive = true
                player = audio
                guard audio.play() else { throw URLError(.cannotDecodeContentData) }
                isPlaying = true
                while audio.isPlaying {
                    try await Task.sleep(for: .milliseconds(200))
                }
                stop()
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                failedTaxonID = taxonID
            }
        }
    }

    func stop(for taxonID: Int) {
        if activeTaxonID == taxonID { stop() }
        if failedTaxonID == taxonID { failedTaxonID = nil }
    }

    private func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        if sessionIsActive {
            try? AVAudioSession.sharedInstance().setActive(false)
            sessionIsActive = false
        }
        activeSoundID = nil
        activeTaxonID = nil
        isPlaying = false
    }
}
