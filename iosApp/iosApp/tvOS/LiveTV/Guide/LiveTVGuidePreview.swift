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
    private(set) var playingStreamID: Int? {
        didSet { LiveTVOnAir.shared.previewPlaying = playingStreamID != nil }
    }

    /// How long focus rests on a channel before its picture starts.
    static let restDelay: TimeInterval = 1.2
    /// After a preview stream closes, the next one on the same account waits
    /// at least this long. Providers take a while to notice a connection
    /// has closed and keep counting it meanwhile: opening a stream every
    /// second or so while browsing showed 5 of 5 connections in use.
    static let reopenGap: TimeInterval = 3
    /// When each account's last preview stream closed.
    private static var lastClosed: [String: Date] = [:]

    /// The wait before previewing a channel on `accountID`: the rest delay,
    /// or longer while the last preview's connection is still settling.
    static func startDelay(accountID: String, now: Date = Date()) -> TimeInterval {
        let sinceClose = lastClosed[accountID].map { now.timeIntervalSince($0) } ?? .infinity
        return max(restDelay, reopenGap - sinceClose)
    }

    /// Created with the first preview and kept while the guide shows; let go
    /// when it is covered or left, so no idle engine sits under the player.
    /// The tile mounts its picture as soon as it exists.
    private(set) var engine: AetherEngine?
    /// A stream was opened since the last stop (moving over channels before
    /// any picture started has nothing to stop).
    @ObservationIgnored private var streaming = false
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
        // Nothing to preview: the guide is covered or hidden.
        guard let channel else { return stop(releasingEngine: true) }
        guard channel.accountID != target?.accountID || channel.streamID != target?.streamID else { return }
        stop()
        guard settings.livePreview else { return }
        target = channel
        let delay = Self.startDelay(accountID: channel.accountID)
        startTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.start(channel)
        }
    }

    /// Stops the picture and closes its connection (the guide is covered,
    /// left, or a channel is about to play full screen).
    func stop(releasingEngine: Bool = false) {
        startTask?.cancel()
        startTask = nil
        // A stream still opening is told to stop opening, too.
        currentLoad?.task.cancel()
        target = nil
        if playingStreamID != nil { playingStreamID = nil }
        phaseWatch = nil
        if streaming {
            LiveTVCrashRecorder.note("preview stop")
            streaming = false
            if let accountID = lease?.accountID { Self.lastClosed[accountID] = Date() }
            engine?.stop(resetDisplayCriteria: false)
            LiveTVPlaybackLog.shared.endCapture("preview")
        }
        releaseLease()
        if releasingEngine, engine != nil { engine = nil }
    }

    private func start(_ channel: LiveTVChannel) async {
        guard let url = LiveTVLiveStream.url(for: channel, settings: settings) else { return }
        let maxConnections = (try? await LiveTVStore.shared.status(for: channel.accountID))?.maxConnections
        guard isTarget(channel), !Task.isCancelled else { return }
        // One load at a time on the engine: a stream stopped while it was
        // still opening (`stop` cancels it) gets up to two seconds to unwind
        // before the next one opens on the same engine. A slow server can't
        // hold the next preview up for longer; a new engine waits for nothing.
        var waited = 0
        while let pending = currentLoad, let engine, pending.engine == ObjectIdentifier(engine), waited < 20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard isTarget(channel), !Task.isCancelled else { return }
            waited += 1
        }
        let lease = await LiveTVConnectionBudget.shared.acquire(
            accountID: channel.accountID, streamID: channel.streamID, maxConnections: maxConnections
        ) { [weak self] lease in await self?.evicted(lease) }
        guard isTarget(channel), !Task.isCancelled else {
            await LiveTVConnectionBudget.shared.release(lease)
            return
        }
        self.lease = lease
        // Taken by a newer stream before it was stored here: don't open.
        guard await LiveTVConnectionBudget.shared.isOpen(lease) else { return evicted(lease) }
        guard isTarget(channel), !Task.isCancelled else { return releaseLease() }
        Self.active = self
        guard let engine = makeEngine() else { return releaseLease() }
        engine.volume = 0
        streaming = true
        LiveTVCrashRecorder.note("preview open stream \(channel.streamID)")
        let log = LiveTVPlaybackLog.shared
        log.beginCapture("preview")
        log.log("preview", "start #\(channel.number) \(channel.name) (stream \(channel.streamID)) "
                + "maxConnections=\(String(describing: maxConnections))")
        phaseWatch = engine.$playbackPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                guard let self, self.isTarget(channel) else { return }
                log.log("preview", "engine phase \(String(describing: phase))")
                switch phase {
                case .playing: self.playingStreamID = channel.streamID
                case .error: self.playingStreamID = nil
                default: break
                }
            }
        let options = Self.options(userAgent: settings.userAgent)
        let token = UUID()
        let load = Task { @MainActor [weak self] in
            do {
                try await engine.load(url: url, options: options)
            } catch is CancellationError {
            } catch {
                // The tile keeps its artwork; the channel itself may still play.
                Self.logger.info("Preview did not start: \(String(describing: error), privacy: .public)")
                log.log("preview", "load threw: \(String(describing: error)) errorInfo=\(String(describing: engine.errorInfo))")
                if let self, self.isTarget(channel) { self.stop() }
            }
            if self?.currentLoad?.token == token { self?.currentLoad = nil }
        }
        currentLoad = PendingLoad(token: token, engine: ObjectIdentifier(engine), task: load)
        await withTaskCancellationHandler { await load.value } onCancel: { load.cancel() }
    }

    /// The engine's load in progress, if any (see `start`).
    private struct PendingLoad {
        let token: UUID
        let engine: ObjectIdentifier
        let task: Task<Void, Never>
    }
    @ObservationIgnored private var currentLoad: PendingLoad?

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

    /// Another stream on the account needed this one's connection: the
    /// picture stops (the budget has already let go of the lease).
    private func evicted(_ evictedLease: LiveTVConnectionBudget.Lease) {
        guard lease == evictedLease else { return }
        lease = nil
        // The provider keeps counting this connection for a while: the next
        // preview waits the reopen gap (`stop` can't record it, the lease is
        // already gone).
        Self.lastClosed[evictedLease.accountID] = Date()
        LiveTVPlaybackLog.shared.log("preview", "closed: the account's connection was needed elsewhere")
        stop()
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
        active?.stop(releasingEngine: true)
    }

    private func releaseLease() {
        guard let lease else { return }
        self.lease = nil
        Task { await LiveTVConnectionBudget.shared.release(lease) }
    }
}
#endif
