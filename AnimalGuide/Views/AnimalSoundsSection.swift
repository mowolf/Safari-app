import AVFAudio
import Observation
import SwiftUI

/// Shown only when the animal has at least one playable recording: the first two right away,
/// the rest of the bundled ones after expanding.
struct AnimalSoundsSection: View {
    let taxonID: Int
    let sounds: TaxonSounds

    /// Recordings shown before the section is expanded.
    private static let previewCount = 2

    @State private var isExpanded = false
    private let playback = SoundPlayback.shared

    var body: some View {
        let playable = sounds.playable
        VStack(alignment: .leading, spacing: 12) {
            Label("Animal Sounds", systemImage: "waveform")
                .font(.title2.bold())
            ForEach(isExpanded ? playable : Array(playable.prefix(Self.previewCount))) { sound in
                recordingRow(sound)
            }
            if playback.failedTaxonID == taxonID {
                Text("This recording couldn’t be played.").foregroundStyle(.secondary)
            }
            if playable.count > Self.previewCount {
                Button {
                    isExpanded.toggle()
                } label: {
                    if isExpanded {
                        Text("Show Fewer Sounds")
                    } else {
                        Text("Show \(playable.count - Self.previewCount) More Sounds")
                    }
                }
            }
            if sounds.hasMoreOnINaturalist && (isExpanded || playable.count <= Self.previewCount) {
                Link(destination: TaxonSounds.iNaturalistURL(taxonID: taxonID)) {
                    Label("More Recordings on iNaturalist", systemImage: "arrow.up.right.square")
                }
            }
        }
        .font(.subheadline)
        .animation(.default, value: isExpanded)
        .onChange(of: isExpanded) { _, expanded in
            guard !expanded else { return }
            // Stop a recording that is about to be hidden.
            let shown = Set(playable.prefix(Self.previewCount).map(\.id))
            if let active = playback.activeSoundID, !shown.contains(active) {
                playback.stop(for: taxonID)
            }
        }
        .onDisappear { playback.stop(for: taxonID) }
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
}

/// Speaker button on the animal photo: plays the first recording, or stops whatever
/// recording of this animal is playing (also one started in the sounds section).
struct AnimalSoundButton: View {
    let taxonID: Int
    let sounds: TaxonSounds

    private let playback = SoundPlayback.shared

    var body: some View {
        let isActive = playback.activeTaxonID == taxonID
        Button {
            if isActive {
                playback.stop(for: taxonID)
            } else if let first = sounds.playable.first {
                playback.toggle(first, taxonID: taxonID)
            }
        } label: {
            Group {
                if isActive && !playback.isPlaying {
                    ProgressView()
                } else {
                    Image(systemName: isActive ? "stop.fill" : "speaker.wave.2.fill")
                        .font(.body.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive ? Text("Stop Animal Sound") : Text("Play Animal Sound"))
        .onDisappear { playback.stop(for: taxonID) }
    }
}

/// Small speaker button on an animal's photo in lists and cards, for animals with a
/// recording: plays the first one without opening the animal page.
struct ListSoundButton: View {
    enum Style { case thumbnail, card }

    let taxonID: Int
    var style: Style = .thumbnail

    @Environment(AnimalLibrary.self) private var library

    var body: some View {
        if let sound = library.listSounds[taxonID] {
            ListSoundButtonContent(taxonID: taxonID, sound: sound, style: style)
        }
    }
}

private struct ListSoundButtonContent: View {
    let taxonID: Int
    let sound: TaxonSound
    let style: ListSoundButton.Style

    private let playback = SoundPlayback.shared

    var body: some View {
        let isActive = playback.activeTaxonID == taxonID
        Button {
            AnimalSoundControl.toggle(taxonID: taxonID, sound: sound)
        } label: {
            Group {
                if isActive && !playback.isPlaying {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isActive ? "stop.fill" : "speaker.wave.2.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .font(style == .card ? .body.weight(.semibold) : .system(size: 10, weight: .bold))
            .foregroundStyle(style == .card ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .frame(width: style == .card ? 44 : 24, height: style == .card ? 44 : 24)
            .background {
                if style == .thumbnail {
                    Circle().fill(isActive ? Color.accentColor : Color.black.opacity(0.55))
                }
            }
            .glassEffect(style == .card ? .regular.interactive() : .identity, in: .circle)
            // A bigger tap target than the small thumbnail badge.
            .contentShape(.circle.inset(by: style == .card ? 0 : -8))
        }
        .buttonStyle(.borderless) // tapping it must not open the animal page
        .accessibilityLabel(isActive ? Text("Stop Animal Sound") : Text("Play Animal Sound"))
    }
}

/// Plays or stops an animal's recording from outside this file (accessibility actions).
@MainActor
enum AnimalSoundControl {
    static func toggle(taxonID: Int, sound: TaxonSound) {
        let playback = SoundPlayback.shared
        if playback.activeTaxonID == taxonID {
            playback.stop(for: taxonID)
        } else {
            playback.toggle(sound, taxonID: taxonID)
        }
    }

    static func isPlaying(taxonID: Int) -> Bool { SoundPlayback.shared.activeTaxonID == taxonID }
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
