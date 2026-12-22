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
                VStack(alignment: .leading, spacing: 2) {
                    Text("This recording couldn’t be played.")
                    if let reason = playback.failureReason {
                        Text(verbatim: reason).font(.caption2)
                    }
                }
                .foregroundStyle(.secondary)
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
                guard !playback.consumesTapAfterLongPress(taxonID) else { return }
                playback.toggle(sound, taxonID: taxonID)
            } label: {
                Group {
                    if isActive && playback.isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: isActive && playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.title)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 44, height: 44)
                .overlay {
                    if isActive && playback.hasStarted { PlaybackProgressRing() }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel(isActive && playback.isPlaying ? Text("Pause Recording") : Text("Play Recording"))
            .stopsSoundOnLongPress(taxonID: taxonID)

            VStack(alignment: .leading, spacing: 3) {
                Text(sound.attribution)
                Link(sound.isXenoCanto ? LocalizedStringKey("Open in Xeno-canto") : LocalizedStringKey("Open in iNaturalist"),
                     destination: sound.observationURL)
                    .font(.caption)
            }
        }
    }
}

/// Speaker button on the animal photo: plays the first recording, or pauses and resumes
/// whatever recording of this animal is playing (also one started in the sounds section).
struct AnimalSoundButton: View {
    let taxonID: Int
    let sounds: TaxonSounds

    private let playback = SoundPlayback.shared

    var body: some View {
        let isActive = playback.activeTaxonID == taxonID
        Button {
            guard !playback.consumesTapAfterLongPress(taxonID) else { return }
            if let first = sounds.playable.first {
                playback.toggleAnimal(taxonID, startingWith: first)
            }
        } label: {
            Group {
                if isActive && playback.isLoading {
                    ProgressView()
                } else {
                    Image(systemName: playback.symbol(for: taxonID))
                        .font(.body.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)
            // Part of the content, inside the glass rim: an overlay on top of the glass
            // didn't line up with it.
            .overlay {
                if isActive && playback.hasStarted { PlaybackProgressRing().padding(2) }
            }
            // Not interactive: the interactive glass stretches when touched, out of round
            // with the ring.
            .glassEffect(.regular, in: .circle)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isActive && playback.isPlaying ? Text("Pause Animal Sound") : Text("Play Animal Sound"))
        .stopsSoundOnLongPress(taxonID: taxonID)
        .onDisappear { playback.stop(for: taxonID) }
    }
}

/// Small speaker button on an animal's photo in lists and cards, for animals with a
/// recording: plays the first one without opening the animal page.
struct ListSoundButton: View {
    enum Style { case thumbnail, card }

    let taxonID: Int
    var style: Style = .thumbnail
    /// Off where the row's own long press opens a context menu (it offers Stop instead).
    var stopsOnLongPress = false

    @Environment(AnimalLibrary.self) private var library

    var body: some View {
        if let sound = library.listSounds[taxonID] {
            ListSoundButtonContent(taxonID: taxonID, sound: sound, style: style, stopsOnLongPress: stopsOnLongPress)
        }
    }
}

private struct ListSoundButtonContent: View {
    let taxonID: Int
    let sound: TaxonSound
    let style: ListSoundButton.Style
    let stopsOnLongPress: Bool

    private let playback = SoundPlayback.shared

    var body: some View {
        let isActive = playback.activeTaxonID == taxonID
        Button {
            guard !playback.consumesTapAfterLongPress(taxonID) else { return }
            AnimalSoundControl.toggle(taxonID: taxonID, sound: sound)
        } label: {
            Group {
                if isActive && playback.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: playback.symbol(for: taxonID))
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
            .overlay {
                if isActive && playback.hasStarted {
                    PlaybackProgressRing(lineWidth: style == .card ? 3 : 2,
                                         color: style == .card ? .accentColor : .white)
                        .padding(style == .card ? 2 : 0)
                }
            }
            // Under the ring, and not interactive (see `AnimalSoundButton`).
            .glassEffect(style == .card ? .regular : .identity, in: .circle)
            // A bigger tap target than the small thumbnail badge.
            .contentShape(.circle.inset(by: style == .card ? 0 : -8))
        }
        .buttonStyle(.borderless) // tapping it must not open the animal page
        .accessibilityLabel(isActive && playback.isPlaying ? Text("Pause Animal Sound") : Text("Play Animal Sound"))
        .stopsSoundOnLongPress(taxonID: taxonID, isEnabled: stopsOnLongPress)
    }
}

/// "Stop Animal Sound" for a row's context menu while the animal's recording plays or is paused.
struct StopSoundMenuButton: View {
    let taxonID: Int

    private let playback = SoundPlayback.shared

    var body: some View {
        if playback.activeTaxonID == taxonID {
            Button("Stop Animal Sound", systemImage: "stop.fill") { playback.stop(for: taxonID) }
        }
    }
}

private struct StopSoundOnLongPress: ViewModifier {
    let taxonID: Int
    let isEnabled: Bool

    private let playback = SoundPlayback.shared
    @State private var stops = 0

    func body(content: Content) -> some View {
        let isActive = isEnabled && playback.activeTaxonID == taxonID
        content
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                guard playback.activeTaxonID == taxonID else { return }
                playback.stopFromLongPress(taxonID)
                stops += 1
            }, isEnabled: isActive)
            .sensoryFeedback(.impact, trigger: stops)
            .accessibilityActions {
                if isActive {
                    Button("Stop Animal Sound") { playback.stop(for: taxonID) }
                }
            }
    }
}

private extension View {
    /// Holding the button stops the recording and rewinds it (a tap only pauses).
    func stopsSoundOnLongPress(taxonID: Int, isEnabled: Bool = true) -> some View {
        modifier(StopSoundOnLongPress(taxonID: taxonID, isEnabled: isEnabled))
    }
}

/// Plays or stops an animal's recording from outside this file (accessibility actions).
@MainActor
enum AnimalSoundControl {
    static func toggle(taxonID: Int, sound: TaxonSound) {
        SoundPlayback.shared.toggleAnimal(taxonID, startingWith: sound)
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
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playback.isPlaying)) { _ in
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
    /// Why the last recording failed, shown small in the sounds section.
    private(set) var failureReason: String?
    private(set) var isPlaying = false
    /// Paused by a tap (or an interruption such as a call); a tap resumes it.
    private(set) var isPaused = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    /// The button's tap still fires when a long press is released: it must not start again.
    @ObservationIgnored private var longPressStop: (taxonID: Int, date: Date)?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(sessionInterrupted),
                                               name: AVAudioSession.interruptionNotification,
                                               object: AVAudioSession.sharedInstance())
    }

    /// A recording is chosen but still downloading or opening.
    var isLoading: Bool { activeSoundID != nil && !isPlaying && !isPaused }
    /// Playing or paused: the progress ring shows.
    var hasStarted: Bool { isPlaying || isPaused }

    /// The speaker buttons' symbol for an animal (not while loading).
    func symbol(for taxonID: Int) -> String {
        if activeTaxonID == taxonID { return isPlaying ? "pause.fill" : "play.fill" }
        return failedTaxonID == taxonID ? "speaker.slash.fill" : "speaker.wave.2.fill"
    }

    /// Plays `sound`; tapping the one already chosen pauses or resumes it.
    func toggle(_ sound: TaxonSound, taxonID: Int) {
        if activeSoundID == sound.id && activeTaxonID == taxonID {
            pauseOrResume()
            return
        }
        stop()
        failedTaxonID = nil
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
                audio.delegate = self
                player = audio
                try startPlaying(audio)
                isPlaying = true
            } catch {
                guard !Task.isCancelled else { return }
                stop()
                failedTaxonID = taxonID
                failureReason = error.localizedDescription
            }
        }
    }

    /// How far the playing recording is, from 0 to 1 (not observed: read by a timeline).
    var progress: Double {
        guard let player, player.duration > 0 else { return 0 }
        return min(1, player.currentTime / player.duration)
    }

    /// For the speaker buttons: pauses or resumes whichever recording of the animal is
    /// chosen (also one from the sounds section), else starts `sound`.
    func toggleAnimal(_ taxonID: Int, startingWith sound: TaxonSound) {
        if activeTaxonID == taxonID {
            pauseOrResume()
        } else {
            toggle(sound, taxonID: taxonID)
        }
    }

    private func pauseOrResume() {
        if isPlaying {
            player?.pause()
            isPlaying = false
            isPaused = true
        } else if isPaused, let player {
            do {
                try startPlaying(player)
                isPlaying = true
                isPaused = false
            } catch {
                let taxonID = activeTaxonID
                stop()
                failedTaxonID = taxonID
                failureReason = error.localizedDescription
            }
        } else {
            stop() // still loading: cancel it
        }
    }

    func stopFromLongPress(_ taxonID: Int) {
        stop(for: taxonID)
        longPressStop = (taxonID, .now)
    }

    /// True for the tap that ends a long press (released within a moment of the stop).
    func consumesTapAfterLongPress(_ taxonID: Int) -> Bool {
        guard let stop = longPressStop else { return false }
        longPressStop = nil
        return stop.taxonID == taxonID && Date.now.timeIntervalSince(stop.date) < 1.5
    }

    func stop(for taxonID: Int) {
        if activeTaxonID == taxonID { stop() }
        if failedTaxonID == taxonID { failedTaxonID = nil }
    }

    /// Switches the audio session on before every start: iOS can switch it off (in the
    /// background, after an interruption) without telling the app. It is never switched off
    /// by the app: doing that between recordings made the next one fail. Mixing with others,
    /// so other apps' audio goes on.
    private func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || !session.categoryOptions.contains(.mixWithOthers) {
            try session.setCategory(.playback, options: .mixWithOthers)
        }
        try session.setActive(true)
    }

    /// Plays `audio`, retrying once with a fresh session if it doesn't start.
    private func startPlaying(_ audio: AVAudioPlayer) throws {
        try activateSession()
        if audio.play() { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        audio.prepareToPlay()
        guard audio.play() else { throw URLError(.cannotDecodeContentData) }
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
        isPaused = false
    }

    /// Called right when a recording ends (polling for the end left a moment in which the
    /// button still showed Stop, so tapping it to play again stopped instead).
    private func finished(_ id: ObjectIdentifier, failed: Bool) {
        guard let player, ObjectIdentifier(player) == id else { return }
        let taxonID = activeTaxonID
        stop()
        if failed {
            failedTaxonID = taxonID
            failureReason = String(localized: "The recording stopped with an error.")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id, failed: !flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in self.finished(id, failed: true) }
    }

    /// A call or another app's audio paused the recording: show it as paused, so a tap resumes it.
    @objc nonisolated private func sessionInterrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        Task { @MainActor in self.interrupted() }
    }

    private func interrupted() {
        guard isPlaying else { return }
        player?.pause()
        isPlaying = false
        isPaused = true
    }
}
