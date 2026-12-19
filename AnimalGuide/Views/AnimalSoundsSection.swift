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
                .overlay {
                    if isActive && playback.isPlaying { PlaybackProgressRing() }
                }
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
                    Image(systemName: isActive ? "stop.fill"
                          : playback.failedTaxonID == taxonID ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.body.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)
            .glassEffect(.regular.interactive(), in: .circle)
            .overlay {
                if isActive && playback.isPlaying { PlaybackProgressRing() }
            }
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
                    Image(systemName: isActive ? "stop.fill"
                          : playback.failedTaxonID == taxonID ? "speaker.slash.fill" : "speaker.wave.2.fill")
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
            .overlay {
                if isActive && playback.isPlaying {
                    PlaybackProgressRing(lineWidth: style == .card ? 3 : 2,
                                         color: style == .card ? .accentColor : .white)
                }
            }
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

/// A line running around a play button while its recording plays, showing how far it is.
private struct PlaybackProgressRing: View {
    var lineWidth: CGFloat = 3
    var color: Color = .accentColor

    private let playback = SoundPlayback.shared

    var body: some View {
        // Redrawn by the timeline, not by observing the player's time.
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            ZStack {
                Circle()
                    .stroke(color.opacity(0.25), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: playback.progress)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(lineWidth / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One active recording across all animal pages, including the swipeable pager.
@MainActor
@Observable
private final class SoundPlayback: NSObject, AVAudioPlayerDelegate {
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
                let audio: AVAudioPlayer
                do {
                    audio = try AVAudioPlayer(contentsOf: url)
                } catch {
                    // A damaged saved copy would fail every time: download it again next time.
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                try activateSession()
                audio.delegate = self
                player = audio
                guard audio.play() else { throw URLError(.cannotDecodeContentData) }
                isPlaying = true
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                failedTaxonID = taxonID
            }
        }
    }

    /// How far the playing recording is, from 0 to 1 (not observed: read by a timeline).
    var progress: Double {
        guard let player, player.duration > 0 else { return 0 }
        return min(1, player.currentTime / player.duration)
    }

    func stop(for taxonID: Int) {
        if activeTaxonID == taxonID { stop() }
        if failedTaxonID == taxonID { failedTaxonID = nil }
    }

    /// Activated once and kept active: switching it off after each recording and on again
    /// for the next one could fail while the old player was still winding down, and the
    /// next recording then didn't play. Mixing with others, so other apps' audio goes on.
    private func activateSession() throws {
        guard !sessionIsActive else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: .mixWithOthers)
        try session.setActive(true)
        sessionIsActive = true
        NotificationCenter.default.addObserver(self, selector: #selector(sessionInterrupted),
                                               name: AVAudioSession.interruptionNotification, object: session)
    }

    private func stop() {
        task?.cancel()
        task = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        activeSoundID = nil
        activeTaxonID = nil
        isPlaying = false
    }

    /// Called right when a recording ends (polling for the end left a moment in which the
    /// button still showed Stop, so tapping it to play again stopped instead).
    private func finished(_ id: ObjectIdentifier, failed: Bool) {
        guard let player, ObjectIdentifier(player) == id else { return }
        let taxonID = activeTaxonID
        stop()
        if failed { failedTaxonID = taxonID }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id, failed: !flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id, failed: true) }
    }

    /// A call or another app's audio paused the recording: reset, so the next tap plays it again.
    @objc nonisolated private func sessionInterrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        Task { @MainActor in self.stop() }
    }
}
