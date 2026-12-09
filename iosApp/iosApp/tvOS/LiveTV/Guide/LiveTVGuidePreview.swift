#if os(tvOS)
import AetherEngine
import Combine
import Foundation
import Observation
import os

/// The live picture in the guide's preview tile: the channel the guide rests
/// on, muted.
///
/// It never changes the TV's mode. The app owns the display criteria for
/// this engine and writes none, and Match Content is reported off, so an HDR
/// channel is tone-mapped into whatever the TV shows and a 50 fps channel
/// plays at the menu's rate: moving over the guide never blanks the screen.
/// Only this preview works that way; the full-screen player still matches
/// frame rate and dynamic range.
///
/// A channel plays once focus has rested on it for `restDelay`, so scrolling
/// opens no streams, and at most one preview stream is open at a time, under
/// the account's connection budget. The full-screen player stops it before
/// opening its own stream (`stopActive()`), so an account allowed a single
/// connection never has two open.
@MainActor
@Observable
final class LiveTVGuidePreview {
    /// The stream whose picture is on screen (its first frame has arrived).
    private(set) var playingStreamID: Int?

    /// How long focus rests on a channel before its picture starts.
    static let restDelay: UInt64 = 900_000_000

    /// Created with the first preview and kept while the guide is alive; the
    /// tile mounts its picture as soon as it exists.
    private(set) var engine: AetherEngine?
    @ObservationIgnored private var target: LiveTVChannel?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var lease: LiveTVConnectionBudget.Lease?
    @ObservationIgnored private var phaseWatch: AnyCancellable?
    @ObservationIgnored private let settings: LiveTVSettings
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Preview")

    init(settings: LiveTVSettings = .shared) {
        self.settings = settings
    }

    /// The guide now rests on `channel` (nil: nothing to preview). The old
    /// picture stops at once; the new one starts after `restDelay`.
    func show(_ channel: LiveTVChannel?) {
        guard channel?.accountID != target?.accountID || channel?.streamID != target?.streamID else { return }
        stop()
        guard let channel, settings.livePreview else { return }
        target = channel
        startTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.restDelay)
            guard !Task.isCancelled else { return }
            await self?.start(channel)
        }
    }

    /// Stops the picture and closes its connection (the guide is covered,
    /// left, or a channel is about to play full screen).
    func stop() {
        startTask?.cancel()
        startTask = nil
        target = nil
        playingStreamID = nil
        phaseWatch = nil
        engine?.stop(resetDisplayCriteria: false)
        releaseLease()
    }

    private func start(_ channel: LiveTVChannel) async {
        guard let account = LiveTVAccountStore.shared.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = LiveTVAccountStore.shared.credentials(for: account)
        else { return }
        let format = LiveTVChannelPrefs.shared.entry(accountID: channel.accountID, streamID: channel.streamID).format
            .flatMap(XtreamLiveFormat.init(rawValue:)) ?? settings.streamFormat
        let url = XtreamEndpoint.liveStream(streamID: channel.streamID, format: format).url(for: credentials)
        let maxConnections = (try? await LiveTVStore.shared.status(for: channel.accountID))?.maxConnections
        guard isTarget(channel), !Task.isCancelled else { return }
        let lease = await LiveTVConnectionBudget.shared.acquire(
            accountID: channel.accountID, streamID: channel.streamID, maxConnections: maxConnections
        ) { _ in }
        guard isTarget(channel), !Task.isCancelled else {
            await LiveTVConnectionBudget.shared.release(lease)
            return
        }
        self.lease = lease
        Self.active = self
        guard let engine = makeEngine() else { return releaseLease() }
        engine.volume = 0
        phaseWatch = engine.$playbackPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                guard let self, self.isTarget(channel) else { return }
                switch phase {
                case .playing: self.playingStreamID = channel.streamID
                case .error: self.playingStreamID = nil
                default: break
                }
            }
        do {
            try await engine.load(url: url, options: Self.options(userAgent: settings.userAgent))
        } catch is CancellationError {
        } catch {
            // The tile keeps its artwork; the channel itself may still play.
            Self.logger.info("Preview did not start: \(String(describing: error), privacy: .public)")
            if isTarget(channel) { stop() }
        }
    }

    /// Live, muted, and never a display switch: the app owns the criteria
    /// and writes none, Match Content reads off (HDR is tone-mapped), and
    /// no HDR master is tried (a refusal would be remembered for the full
    /// player too).
    nonisolated static func options(userAgent: String) -> LoadOptions {
        var options = LoadOptions(
            httpHeaders: ["User-Agent": userAgent, "Accept": "*/*"],
            matchContentEnabled: false,
            panelIsInHDRMode: false,
            attemptsHDRMasterOnUnprovenPanel: false,
            isLive: true,
            liveJoinProfile: .fastZap,
            autoplay: true
        )
        options.displayCriteriaOwner = .host
        return options
    }

    private func isTarget(_ channel: LiveTVChannel) -> Bool {
        target?.accountID == channel.accountID && target?.streamID == channel.streamID
    }

    private func makeEngine() -> AetherEngine? {
        if let engine { return engine }
        engine = try? AetherEngine()
        return engine
    }

    /// The preview holding a stream, if any.
    private static weak var active: LiveTVGuidePreview?

    /// Stops whichever preview holds a stream: the full-screen player calls
    /// it before opening its own.
    static func stopActive() {
        active?.stop()
    }

    private func releaseLease() {
        guard let lease else { return }
        self.lease = nil
        Task { await LiveTVConnectionBudget.shared.release(lease) }
    }
}
#endif
