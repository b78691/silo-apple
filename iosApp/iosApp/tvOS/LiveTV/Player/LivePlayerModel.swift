#if os(tvOS)
import AetherEngine
import AVFoundation
import Combine
import Foundation
import Observation
import UIKit
import os

/// What to play.
struct LiveTVPlaybackRequest: Identifiable, Equatable {
    enum Mode: Equatable {
        case live
        /// A past or airing programme from its start, through the provider's
        /// catch-up archive (`tv_archive` channels only).
        case catchUp(LiveTVProgramme)
    }

    var id = UUID()
    var channel: IPTVChannel
    /// The channels Up/Down zaps through (the current category).
    var lineup: [IPTVChannel]
    var mode: Mode
    /// Opens in Multiview with this channel (the guide's Add to Multiview).
    var startsInMultiview = false
    /// More pictures for that Multiview (Sports' Watch all live).
    var multiviewExtras: [IPTVChannel] = []
}

/// One second of HUD telemetry.
struct LiveTVStatsSample: Equatable {
    var bitrateMbps: Double?
}

/// The live player: one `AetherEngine`, driven directly (Silo's VOD
/// `PlayerViewModel` is not used). Maps the engine's live clock onto the
/// current programme so the scrubber can show where the DVR window starts,
/// the live edge, and the playhead.
@MainActor
@Observable
final class LivePlayerModel {
    enum Phase: Equatable { case starting, playing, paused, buffering, reconnecting, failed(String) }

    private(set) var channel: IPTVChannel
    private(set) var lineup: [IPTVChannel]
    private(set) var mode: LiveTVPlaybackRequest.Mode
    /// The channel watched before this one (Previous Channel), from Recent.
    private(set) var previousChannel: IPTVChannel?
    private(set) var programme: LiveTVProgramme?
    private(set) var upNext: LiveTVProgramme?
    private(set) var phase: Phase = .starting
    private(set) var now: Date

    /// Seconds the playhead is behind live (0 at the edge).
    private(set) var behindLive: TimeInterval = 0
    /// Oldest wall time the session can rewind to, if it can rewind at all.
    private(set) var rewindFloor: Date?
    /// Catch-up: seconds played from the programme's start.
    private(set) var catchUpPosition: TimeInterval = 0

    var controlsVisible = true
    var statsVisible: Bool
    /// Live match stats (Playback Menu): off until the viewer turns them on.
    @ObservationIgnored let matchStats = LiveMatchStatsController()

    /// Resolution, HDR and frame-rate pills under the programme title.
    private(set) var streamBadges = LiveStreamBadges()

    // HUD
    private(set) var samples: [LiveTVStatsSample] = []
    private(set) var startedAt: Date
    private(set) var reconnects = 0

    @ObservationIgnored let engine: AetherEngine?
    /// The playing channel's account's guide (follows a switch to another account).
    @ObservationIgnored private var guide: LiveTVGuideSource?
    @ObservationIgnored private let settings: IPTVSettings
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var lease: LiveTVConnectionBudget.Lease?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectAttempt = 0
    /// The wait before a reconnect: cancelled by a new load, a channel
    /// change and closing, so it can't reopen a stream nobody is watching.
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?

    /// Why the channel or replay isn't playing (with `phase == .failed`).
    private(set) var problem: LivePlaybackProblem?
    /// Other versions of the channel to try instead (with `problem`).
    private(set) var backups: [IPTVChannelVersion] = []
    /// The other channels of its category, to pick from (with `problem`).
    private(set) var categoryChannels: IPTVCategoryChannels?
    /// The player just switched to one by itself.
    private(set) var backupNotice: IPTVBackupNotice?
    /// Versions that failed since the viewer picked a channel, and when.
    @ObservationIgnored private var failedVersions: [String: Date] = [:]
    /// A failure is being looked into (the account, the stream).
    private(set) var isDiagnosing = false
    /// Fails a load that shows no picture (`firstPictureTimeout…`).
    @ObservationIgnored private var watchdogTask: Task<Void, Never>?
    /// The current load, so a late watchdog or error from an earlier one is ignored.
    @ObservationIgnored private var loadToken = UUID()
    /// The load whose failure is already being handled.
    @ObservationIgnored private var failedToken: UUID?
    /// This load has shown a picture.
    @ObservationIgnored private var hadPicture = false
    /// The replay (or live session) has shown a picture since it was opened,
    /// across resumes: a later failure resumes rather than starting over.
    @ObservationIgnored private var hadPictureThisMode = false
    /// Catch-up: seconds into the programme the current request starts at.
    @ObservationIgnored private var catchUpOffset: TimeInterval = 0
    /// Catch-up: the archive's container (HLS after MPEG-TS failed to start).
    @ObservationIgnored private var catchUpFormat: XtreamLiveFormat = .mpegTS

    // Format fallback: the other container, tried once when a channel fails.
    @ObservationIgnored private var formatOverride: XtreamLiveFormat?
    @ObservationIgnored private var triedOtherFormat = false
    // Per-channel subtitle choice, applied once its tracks are known.
    @ObservationIgnored private var subtitlePrefApplied = false
    // Rebuffers in the last `healthWindow` seconds.
    @ObservationIgnored private var rebuffers: [Date] = []

    /// The playing channel is in its account's Favourites.
    private(set) var isFavourite = false

    /// The stream keeps rebuffering: the player offers a fix.
    private(set) var healthWarning = false
    static let healthWindow: TimeInterval = 90
    static let healthRebuffers = 3
    /// The warning goes by itself after this long playing without a rebuffer.
    static let healthSettle: TimeInterval = 60

    /// Sleep timer: playback stops at this time.
    private(set) var sleepAt: Date?
    /// The sleep timer ran out: the view closes the player.
    private(set) var sleepTriggered = false
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Player")

    /// `engine == nil` is demo mode (screenshots): state is set directly.
    /// `handedOver`: the channel, already playing on `engine` (the guide's
    /// preview of it), for `start` to go on with.
    init(request: LiveTVPlaybackRequest, engine: AetherEngine?, handedOver: LiveTVOpenStream? = nil,
         guide: LiveTVGuideSource?,
         settings: IPTVSettings = .shared, clock: @escaping () -> Date = { Date() }) {
        channel = request.channel
        lineup = request.lineup
        mode = request.mode
        self.engine = engine
        self.guide = guide
        self.settings = settings
        self.clock = clock
        now = clock()
        startedAt = clock()
        statsVisible = settings.showStatsHUD
        self.handedOver = handedOver
        bindEngine()
        refreshFavourite()
    }

    /// Re-reads whether the playing channel is a favourite (after a change
    /// to the channel or to the favourites).
    func refreshFavourite() {
        isFavourite = LiveTVAccountStore.shared.favourites(channel.accountID).contains(channel.streamID)
    }

    // MARK: Derived

    var isAtLiveEdge: Bool {
        if case .catchUp = mode { return false }
        return behindLive < 2
    }

    /// Wall time of the playhead.
    var playheadTime: Date {
        switch mode {
        case .live: return now.addingTimeInterval(-behindLive)
        case .catchUp(let p): return p.start.addingTimeInterval(catchUpPosition)
        }
    }

    /// Seconds behind real time, live or catch-up.
    var secondsBehindNow: TimeInterval { max(now.timeIntervalSince(playheadTime), 0) }

    /// The playing channel's playlist (account) name, shown beside the
    /// stream pills so a viewer with several providers knows which one is
    /// playing. Nil with a single account (nothing to tell apart).
    var providerName: String? {
        Self.providerName(accountID: channel.accountID, accounts: LiveTVAccountStore.shared.accounts)
    }

    nonisolated static func providerName(accountID: String, accounts: [LiveTVAccount]) -> String? {
        guard accounts.count > 1,
              let name = accounts.first(where: { $0.id == accountID })?.name
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else { return nil }
        return name
    }


    // MARK: Lifecycle

    func start() {
        isStopped = false
        if !isLogging {
            isLogging = true
            LiveTVPlaybackLog.shared.beginCapture("player")
        }
        plog("player opened: \(channelLabel) \(modeLabel)")
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        Task { await loadListings() }
        Task { await loadPreviousChannel() }
        guard engine != nil else { return }
        observeAppLifecycle()
        loadCurrent()
    }

    /// Closes the stream. `keepDisplayMode`: Multiview takes over and
    /// decides the TV's mode, so it isn't handed back to the menu's first.
    /// Only the first call does anything (the view's disappearance calls it
    /// again).
    func stop(keepDisplayMode: Bool = false) {
        guard !isStopped else { return }
        isStopped = true
        plog("player closed (keepDisplayMode=\(keepDisplayMode)) after \(reconnects) reconnects")
        if isLogging {
            isLogging = false
            LiveTVPlaybackLog.shared.endCapture("player")
        }
        lifecycle.removeAll()
        tickTask?.cancel()
        loadTask?.cancel()
        reconnectTask?.cancel()
        watchdogTask?.cancel()
        dropHandedOver()
        engine?.stop(resetDisplayCriteria: !keepDisplayMode)
        if !keepDisplayMode { LiveTVDisplayCriteria.release() }
        releaseLease()
    }

    @ObservationIgnored private var isStopped = false
    /// Counted in `LiveTVPlaybackLog` (engine lines are kept while open).
    @ObservationIgnored private var isLogging = false
    /// When the current load was asked for, for time-to-picture.
    @ObservationIgnored private var loadStartedAt: Date?
    @ObservationIgnored private var lastLoggedEnginePhase = ""
    @ObservationIgnored private var lastLoggedStream = ""
    @ObservationIgnored private var lastStatsLog = Date.distantPast

    /// Milliseconds since the current load was asked for.
    func msSinceLoad() -> Int {
        loadStartedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? -1
    }

    // MARK: Letting go of an idle stream

    /// The stream was closed while the player stayed open (paused too long,
    /// or the app went to the background). Play opens it again: live at the
    /// edge, a replay where it was.
    @ObservationIgnored private(set) var streamClosed = false
    @ObservationIgnored private var pausedSince: Date?
    /// Playing when the app went to the background: it plays again on return.
    @ObservationIgnored private var resumeOnForeground = false
    @ObservationIgnored private var lifecycle: Set<AnyCancellable> = []
    /// A paused stream still holds one of the account's connections (the
    /// provider counts it), so after this long paused it is closed.
    static let closePausedStreamAfter: TimeInterval = 60

    /// The app runs on in the background (Silo has the audio background
    /// mode), so without this the stream kept its provider connection, and
    /// kept downloading, after Home or TV until the app was killed.
    private func observeAppLifecycle() {
        lifecycle.removeAll()
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isStopped else { return }
                if !self.streamClosed { self.resumeOnForeground = self.phase != .paused }
                self.closeStream(reason: "app in background")
            }
            .store(in: &lifecycle)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.isStopped, self.resumeOnForeground else { return }
                self.resumeOnForeground = false
                self.reopenStream()
            }
            .store(in: &lifecycle)
    }

    /// Closes the connection but keeps the player (paused, place kept).
    private func closeStream(reason: String) {
        guard engine != nil, !isStopped, !streamClosed else { return }
        if case .failed = phase { return }
        streamClosed = true
        pausedSince = nil
        bufferingSince = nil
        loadTask?.cancel()
        reconnectTask?.cancel()
        reconnectWaiting = false
        watchdogTask?.cancel()
        engine?.stop(resetDisplayCriteria: false)
        releaseLease()
        phase = .paused
        Self.logger.info("Live stream closed: \(reason, privacy: .public)")
        plog("stream closed: \(reason)")
    }

    /// Play after `closeStream`: live from the edge (the provider has
    /// nothing older), a replay from where it stopped.
    private func reopenStream() {
        guard streamClosed, !isStopped else { return }
        plog("stream reopened")
        switch mode {
        case .live: goLive()
        case .catchUp: resumeCatchUp(at: catchUpPosition)
        }
    }

    private func closeStreamIfPausedTooLong() {
        guard phase == .paused, !streamClosed else {
            pausedSince = nil
            return
        }
        let at = clock()
        guard let since = pausedSince else {
            pausedSince = at
            return
        }
        if at.timeIntervalSince(since) >= Self.closePausedStreamAfter { closeStream(reason: "paused") }
    }

    private func tick() {
        now = clock()
        if let engine, !streamClosed {
            let c = engine.clock
            switch mode {
            case .live:
                behindLive = max(c.behindLiveSeconds, 0)
                if let range = c.seekableLiveRange {
                    rewindFloor = now.addingTimeInterval(-(c.liveEdgeTime - range.lowerBound))
                } else {
                    rewindFloor = nil
                }
            case .catchUp(let p):
                // Only while the engine has this replay: once it failed (or
                // is reconnecting) the engine is stopped and its clock reads
                // 0, and Try again started the programme from the top.
                if hadPicture, phase == .playing || phase == .paused || phase == .buffering {
                    catchUpPosition = catchUpOffset + c.currentTime
                }
                rewindFloor = p.start
            }
            samples.append(LiveTVStatsSample(bitrateMbps: engine.liveTelemetry?.instantBitrateMbps))
            // Every 5 s while playing, every second while starting, buffering
            // or reconnecting (where problems are), none while paused or failed.
            let every: TimeInterval?
            switch phase {
            case .playing: every = 5
            case .starting, .buffering, .reconnecting: every = 1
            case .paused, .failed: every = nil
            }
            if let every, now.timeIntervalSince(lastStatsLog) >= every, let stats = statsSnapshot() {
                lastStatsLog = now
                plog("stats \(stats)")
            }
        }
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }
        if let programme, playheadTime >= programme.stop { Task { await loadListings() } }
        clearHealthWarningIfSettled()
        checkStuckBuffering()
        closeStreamIfPausedTooLong()
        if let sleepAt, now >= sleepAt {
            self.sleepAt = nil
            sleepChoice = 0
            sleepTriggered = true
        }
    }

    /// The programme under the playhead and the one after, from the cache.
    private func loadListings() async {
        guard let guide else { return }
        let at = playheadTime
        let list = await guide.programmes(for: [channel], from: at.addingTimeInterval(-6 * 3600),
                                          to: at.addingTimeInterval(12 * 3600))[channel.guideKey] ?? []
        programme = list.first { $0.start <= at && at < $0.stop }
        upNext = list.first { $0.start >= (programme?.stop ?? at) }
    }

    // MARK: Loading

    private func streamURL() -> URL? {
        guard let account = LiveTVAccountStore.shared.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = LiveTVAccountStore.shared.credentials(for: account)
        else { return nil }
        switch mode {
        case .live:
            return XtreamEndpoint.liveStream(streamID: channel.streamID, format: currentFormat)
                .url(for: credentials)
        case .catchUp(let p):
            let start = catchUpURLStart(p)
            return XtreamEndpoint.timeshift(
                streamID: channel.streamID, start: start,
                durationMinutes: Int((p.stop.timeIntervalSince(start) / 60).rounded(.up)),
                serverTimeZone: serverTimeZone(), format: catchUpFormat
            ).url(for: credentials)
        }
    }

    /// Where the catch-up request starts: the programme's start plus
    /// `catchUpOffset` (a resume or a seek), on the whole minute, which is
    /// all an Xtream archive address can say.
    private func catchUpURLStart(_ p: LiveTVProgramme) -> Date {
        let wanted = p.start.addingTimeInterval(catchUpOffset).timeIntervalSince1970
        return Date(timeIntervalSince1970: (wanted / 60).rounded(.down) * 60)
    }

    /// Each account's server time zone, from its last status read. By
    /// account: one zone for all let a replay on a second provider, whose
    /// status read failed, ask the archive with the first provider's zone
    /// (hours off, the wrong programme).
    @ObservationIgnored private var serverTimeZones: [String: TimeZone] = [:]
    private func serverTimeZone() -> TimeZone {
        serverTimeZones[channel.accountID] ?? TimeZone(identifier: "UTC")!
    }

    /// A load is under way and not yet handed to the engine: the engine's
    /// phases still arriving are the previous load's (see `loadCurrent`).
    @ObservationIgnored private var ignoresEnginePhases = false
    /// `recoverSource` is waiting out its backoff (2 s, 8 s, 30 s): the stuck
    /// check leaves the stream alone meanwhile, or it reopened it after 20 s,
    /// cancelling the backoff, and the next stall failed outright.
    @ObservationIgnored private var reconnectWaiting = false

    /// How much has to be buffered again before a live channel that stalled
    /// plays on (AetherEngine's `liveRebufferResumeSeconds`).
    ///
    /// Left unset, AVPlayer decides when to resume on its own estimate of the
    /// delivery rate, and at the live edge (no cushion: the default, for the
    /// lowest delay) media only arrives as fast as it plays, so that estimate
    /// can take seconds to be met: a channel that started, hiccuped once and
    /// then sat frozen under "Buffering…". The engine now resumes as soon as
    /// this much stands ready, the same depth a live start begins on (1.5 s).
    /// Zero buffer goes sooner; Larger buffer waits for a deeper one (the
    /// engine keeps it 1 s under AVPlayer's 4 s forward buffer). Live only:
    /// never for the join, a seek or a pause.
    nonisolated static func rebufferResumeSeconds(isLive: Bool, buffer: LiveTVBufferSize) -> Double? {
        guard isLive else { return nil }
        switch buffer {
        case .zero: return 1.0
        case .normal: return 1.5
        case .large: return 3.0
        }
    }

    private func loadOptions() -> LoadOptions {
        var options = Self.options(for: channel, isLive: !isCatchUp, settings: settings)
        if case .catchUp(let p) = mode {
            // An Xtream archive is a forward-only origin: its byte ranges
            // can't be trusted, so the engine reads it front to back with the
            // length the guide gives, and a seek outside what it holds asks
            // for the archive again at the new start (`skip`). HLS archives
            // seek by playlist.
            options.declaredDurationSeconds = max(p.stop.timeIntervalSince(catchUpURLStart(p)), 60)
            options.sequentialOrigin = catchUpFormat == .mpegTS
        }
        return options
    }

    /// How the player opens `channel` live. The guide's preview opens its
    /// stream with the same options, muted (`LiveTVOpenStream.quiet`), so the
    /// player can take it over.
    static func liveOptions(for channel: IPTVChannel, settings: IPTVSettings) -> LoadOptions {
        options(for: channel, isLive: true, settings: settings)
    }

    private static func options(for channel: IPTVChannel, isLive: Bool, settings: IPTVSettings) -> LoadOptions {
        let bufferSize = settings.bufferSize
        var options = LoadOptions(
            httpHeaders: ["User-Agent": settings.userAgent, "Accept": "*/*"],
            // Silo's own HDR / Dolby Vision settings, read the way the VOD
            // player reads them (off: Profile 7 / 8.x play their HDR10 base).
            dolbyVisionHandling: AetherLoadSpec.dolbyVisionHandling(
                hdrEnabled: PlayerSettings.shared.hdrEnabled,
                dolbyVisionEnabled: PlayerSettings.shared.dolbyVisionEnabled
            ),
            matchContentEnabled: PlayerSettings.shared.hdrEnabled && AetherDisplayContext.matchContentEnabled,
            panelIsInHDRMode: AetherDisplayContext.panelIsInHDRMode,
            audioBridgeMode: AetherLoadSpec.defaultAudioBridgeMode,
            objectAudioRendering: AetherObjectAudioPolicy.rendering(enabled: settings.trueHDAtmos),
            isLive: isLive,
            dvrWindowSeconds: isLive && settings.dvrWindowSeconds > 0 ? Double(settings.dvrWindowSeconds) : nil,
            liveBlockingReload: nil,
            liveJoinProfile: bufferSize == .large ? .standard : .fastZap,
            // Zero buffer never adds a cushion, whatever Network buffer says.
            liveEdgeCushionSeconds: isLive && bufferSize != .zero && settings.networkBufferSeconds > 0
                ? Double(settings.networkBufferSeconds) : nil,
            liveRebufferResumeSeconds: rebufferResumeSeconds(isLive: isLive, buffer: bufferSize),
            preferredAudioLanguages: audioLanguagePreference(channel, settings: settings),
            autoplay: true,
            deinterlaceMode: settings.deinterlacing == .software ? .software : AetherLoadSpec.defaultDeinterlaceMode,
            deinterlaceFieldRate: AetherLoadSpec.defaultDeinterlaceFieldRate
        )
        // Frame-rate matching off: the engine writes no display criteria, so
        // the TV stays in the menu's mode and zapping never blanks it.
        if settings.frameRateMatching == .off { options.displayCriteriaOwner = .host }
        if isLive, bufferSize == .zero {
            // Zero buffer: serve the first playlist the moment there is media
            // (no grace), from a single segment of half a second or more
            // instead of waiting for a second one, and let AVPlayer roll on
            // what it holds. The engine never plays closer than its own safe
            // distance; the rest of the delay is the provider's.
            options.liveStartupGraceSeconds = 0
            options.liveStartupSingleSegmentMinimumSeconds = 0.5
            options.liveJoinStartsImmediately = true
        }
        return options
    }

    /// A clean slate for a new load, whichever way it starts; returns the
    /// load's token. A reconnect keeps its retry count, so the 2 s, 8 s, 30 s
    /// backoff still ends; anything else starts afresh.
    private func beginLoad(isReconnect: Bool) -> UUID {
        streamClosed = false
        pausedSince = nil
        bufferingSince = nil
        if !isReconnect { stuckReloads = 0 }
        loadTask?.cancel()
        reconnectTask?.cancel()
        reconnectWaiting = false
        watchdogTask?.cancel()
        phase = .starting
        problem = nil
        backups = []
        categoryChannels = nil
        isDiagnosing = false
        hadPicture = false
        // Phases the old load published and still on their way to the main
        // queue would be taken for this load's (an old error failing it, an
        // old `.playing` cancelling its watchdog): none count until this
        // load is handed to the engine.
        ignoresEnginePhases = true
        let token = UUID()
        loadToken = token
        loadStartedAt = Date()
        lastLoggedEnginePhase = ""
        plog("load \(token.uuidString.prefix(8)): \(channelLabel) \(modeLabel) format=\(isCatchUp ? catchUpFormat.rawValue : currentFormat.rawValue) "
             + "reconnect=\(isReconnect) attempt=\(reconnectAttempt) stuckReloads=\(stuckReloads) buffer=\(bufferSize.rawValue)")
        if !isReconnect { reconnectAttempt = 0 }
        return token
    }

    /// Opens the current channel, or goes on with it when the guide's preview
    /// of it is already playing.
    private func loadCurrent(isReconnect: Bool = false) {
        guard let engine, !isStopped else { return }
        if let open = claimHandedOver() { return takeOver(open) }
        // Channel after channel in quick succession: each start waits a
        // moment, so the ones passed over never open a connection.
        let openDelay = Self.openDelay(sinceLastLoad: loadStartedAt.map { Date().timeIntervalSince($0) },
                                       isReconnect: isReconnect)
        let token = beginLoad(isReconnect: isReconnect)
        playerOwnsDisplay = false
        let channel = self.channel
        // One stream per connection slot: close the old one now, before
        // anything is awaited (and the guide's preview, which may hold the
        // account's only one). Closing it inside the task, after the status
        // read, kept the old channel's connection open for as long as that
        // read queued behind the guide sync, and a run of fast zaps (each
        // cancelling the last before it got that far) kept it open for the
        // whole run. This is the newest load, so nothing newer can be stopped.
        engine.stop(resetDisplayCriteria: false)
        LiveTVGuidePreview.stopActive()
        let previousLease = lease
        lease = nil
        loadTask = Task { [weak self] in
            // Handed back before the new slot is asked for, so the budget
            // never counts the closed stream against the new one.
            if let previousLease { await LiveTVConnectionBudget.shared.release(previousLease, streamed: true) }
            if openDelay > 0 { try? await Task.sleep(nanoseconds: UInt64(openDelay * 1_000_000_000)) }
            guard let self, !Task.isCancelled else { return }
            let status = await LiveTVAccountFacts.status(for: channel.accountID)
            // Replaced meanwhile (a fast zap): the newer load owns the engine.
            guard !Task.isCancelled else { return }
            if let status {
                self.serverTimeZones[channel.accountID] = status.serverTimeZone.flatMap(TimeZone.init(identifier:))
            }
            self.plog("account: maxConnections=\(status.map { String(describing: $0.maxConnections) } ?? "unknown") "
                      + "serverTZ=\(status.map { String(describing: $0.serverTimeZone) } ?? "unknown")")
            guard let url = self.streamURL() else {
                self.show(LivePlaybackProblem(kind: .noAccount, isCatchUp: self.isCatchUp))
                return
            }
            let lease = await LiveTVConnectionBudget.shared.acquire(
                accountID: channel.accountID, streamID: channel.streamID, maxConnections: status?.maxConnections
            ) { [weak self] lease in await self?.evicted(lease, max: status?.maxConnections ?? 1) }
            // Replaced while waiting for the slot: hand it straight back
            // rather than overwrite the newer load's lease.
            guard !Task.isCancelled else {
                await LiveTVConnectionBudget.shared.release(lease)
                return
            }
            self.lease = lease
            // Taken by a newer stream before it was stored here (its `close`
            // then found nothing to stop): don't open over the limit.
            guard await LiveTVConnectionBudget.shared.isOpen(lease) else {
                self.evicted(lease, max: status?.maxConnections ?? 1)
                return
            }
            guard !Task.isCancelled else { return }
            self.plog("connection slot granted after \(self.msSinceLoad()) ms")
            // The guide sync is told, not waited for: it can be in the middle
            // of an import, and the stream doesn't need its answer. The end
            // is reported only after the start, or the sync would stay
            // paused for good.
            let syncPaused = Task { await LiveTVSyncService.shared.streamStarting() }
            defer {
                Task {
                    await syncPaused.value
                    await LiveTVSyncService.shared.streamStartFinished()
                }
            }
            self.startWatchdog(token: token)
            do {
                let options = self.loadOptions()
                self.plog("engine.load options: \(Self.describe(options))")
                // From here the engine's phases are this load's.
                self.ignoresEnginePhases = false
                try await engine.load(url: url, options: options)
                self.plog("engine.load returned after \(self.msSinceLoad()) ms")
                self.startedAt = Date()
                self.samples = []
                if case .live = self.mode {
                    self.noteWatched(channel)
                    await self.loadPreviousChannel()
                }
                // The guide sync stays paused until the picture is up: a 4K
                // or HDR start (decoder, display switch) gets the CPU and
                // the network to itself.
                await self.waitForFirstFrame()
            } catch is CancellationError {
            } catch {
                // A load the next one stopped: its error is not this channel's,
                // and a format retry from here would restart the wrong load.
                guard !Task.isCancelled else { return }
                Self.logger.error("Live load failed: \(String(describing: error), privacy: .public)")
                self.plog("engine.load threw after \(self.msSinceLoad()) ms: \(String(describing: error)) errorInfo=\(self.errorSnapshot())")
                self.handleFailure(token: token, engineMessage: String(describing: error))
            }
        }
    }

    /// The wait before a channel opens. None normally; a short one when the
    /// last start was only just asked for (Up pressed again and again).
    /// Reading the account's status used to take about that long by
    /// accident; with no wait at all, every channel passed over would open a
    /// stream the provider goes on counting.
    nonisolated static func openDelay(sinceLastLoad: TimeInterval?, isReconnect: Bool) -> TimeInterval {
        guard !isReconnect, let sinceLastLoad, sinceLastLoad < 0.8 else { return 0 }
        return 0.25
    }

    /// The channel now plays: it leads Recent, and "Last channel" opens it.
    private func noteWatched(_ channel: IPTVChannel) {
        settings.setLastChannel(channel.streamID, accountID: channel.accountID)
        LiveTVAccountStore.shared.noteWatched(channel.streamID, accountID: channel.accountID)
    }

    // MARK: Taking over a stream that is already playing

    /// The guide's preview of the channel this player opened with, until
    /// `start` goes on with it.
    @ObservationIgnored private var handedOver: LiveTVOpenStream?
    /// The playing stream was taken over: its engine leaves the TV alone, so
    /// the player asks for its frame rate.
    @ObservationIgnored private var playerOwnsDisplay = false
    /// A stream taken over further behind live than this goes to the edge.
    static let takeOverMaxBehind: TimeInterval = 4

    /// The preview's stream, once, if it is still playing the channel wanted.
    private func claimHandedOver() -> LiveTVOpenStream? {
        guard let open = handedOver else { return nil }
        handedOver = nil
        if case .live = mode, formatOverride == nil,
           open.channel.accountID == channel.accountID, open.channel.streamID == channel.streamID,
           open.isReady(settings: settings) { return open }
        // It dropped out on the way: this engine opens the channel afresh,
        // and must not stay muted for it.
        open.close()
        open.engine.volume = 1
        return nil
    }

    private func dropHandedOver() {
        handedOver?.close()
        handedOver = nil
    }

    /// Goes on with a stream that is already playing on this player's engine,
    /// in place of opening one: its sound comes up, and the TV is asked for
    /// its rate.
    private func takeOver(_ open: LiveTVOpenStream) {
        let token = beginLoad(isReconnect: false)
        plog("already playing: taken over from the guide's preview")
        LiveTVGuidePreview.stopActive()
        playerOwnsDisplay = true
        lease = open.lease
        open.engine.volume = 1
        ignoresEnginePhases = false
        // Bound again to hear where the stream already is: playing.
        bindEngine()
        startWatchdog(token: token)
        startedAt = Date()
        samples = []
        noteWatched(channel)
        let limit = LiveTVAccountFacts.maxConnections(channel.accountID) ?? 1
        Task { [weak self] in
            if let lease = open.lease {
                let held = await LiveTVConnectionBudget.shared.keep(lease) { [weak self] lease in
                    await self?.evicted(lease, max: limit)
                }
                // A player closed or zapped on meanwhile has let go of it.
                if !held { self?.evicted(lease, max: limit) }
            }
            await self?.loadPreviousChannel()
        }
        // It hiccuped while it was a preview: back to the live edge.
        if open.engine.clock.behindLiveSeconds > Self.takeOverMaxBehind {
            Task { await open.engine.seekToLiveEdge() }
        }
    }

    /// Returns once the channel plays, fails or pauses, the load is replaced,
    /// or `firstFrameWait` has passed, whichever comes first.
    private func waitForFirstFrame() async {
        let deadline = Date().addingTimeInterval(Self.firstFrameWait)
        while !Task.isCancelled, phase == .starting || phase == .buffering, Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    static let firstFrameWait: TimeInterval = 10
    /// No picture this long after the stream was asked for: it counts as a
    /// failure and is explained, rather than leaving a black screen.
    static let firstPictureTimeoutLive: TimeInterval = 20
    static let firstPictureTimeoutCatchUp: TimeInterval = 30

    private var isCatchUp: Bool {
        if case .catchUp = mode { return true }
        return false
    }

    // MARK: Stuck after the picture started

    /// A live channel that had its picture and has been buffering (or the
    /// engine reconnecting) this long without playing again is stuck. The
    /// first-picture watchdog only covers a load that never showed anything;
    /// without this, a stream that started and then stopped moving buffered
    /// for ever, on every channel when the cause was the Apple TV itself.
    static let stuckBufferingTimeout: TimeInterval = 20
    @ObservationIgnored private var bufferingSince: Date?
    /// Fresh connections already tried for a stall on this channel.
    @ObservationIgnored private var stuckReloads = 0
    /// When the last one was: a stall long after it gets a fresh reopen too.
    @ObservationIgnored private var lastStuckReload: Date = .distantPast

    /// Called every tick: the first stall reopens the stream; a second one is
    /// a failure, explained on the player (the diagnosis tells the provider's
    /// side from the app's or the Apple TV's).
    private func checkStuckBuffering() {
        guard case .live = mode, hadPicture, !isStopped, !reconnectWaiting,
              phase == .buffering || phase == .reconnecting else {
            bufferingSince = nil
            return
        }
        let at = clock()
        guard let since = bufferingSince else {
            bufferingSince = at
            return
        }
        guard at.timeIntervalSince(since) >= Self.stuckBufferingTimeout else { return }
        bufferingSince = nil
        if at.timeIntervalSince(lastStuckReload) > 120 { stuckReloads = 0 }
        if stuckReloads == 0 {
            stuckReloads += 1
            lastStuckReload = at
            reconnects += 1
            Self.logger.error("Live playback stuck buffering; reopening the stream")
            plog("stuck buffering \(Int(Self.stuckBufferingTimeout)) s: reopening the stream")
            loadCurrent(isReconnect: true)
        } else {
            Self.logger.error("Live playback stuck buffering again; giving up")
            plog("stuck buffering again: giving up")
            handleFailure(token: loadToken, engineMessage: LiveTVText.string(
                "livetv.problem.stuck",
                "The picture stopped and never started again. If every channel does this, restart the Apple TV."))
        }
    }

    private func startWatchdog(token: UUID) {
        watchdogTask?.cancel()
        let wait = isCatchUp ? Self.firstPictureTimeoutCatchUp : Self.firstPictureTimeoutLive
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self, !Task.isCancelled, self.loadToken == token, !self.hadPicture, !self.isStopped else { return }
            Self.logger.error("Live load: no picture after \(Int(wait)) s")
            self.plog("watchdog: no picture after \(Int(wait)) s, engine=\(String(describing: self.engine?.playbackPhase)) errorInfo=\(self.errorSnapshot())")
            self.handleFailure(token: token, engineMessage: nil)
        }
    }

    // MARK: Failures

    /// The one way a load ends in failure (an engine error, a thrown load,
    /// the watchdog, a lost source): first the fixes that may work (the other
    /// container for live, resuming or HLS for catch-up), then the cause,
    /// shown on the player. Once per load.
    private func handleFailure(token: UUID, engineMessage: String?) {
        guard token == loadToken, failedToken != token, !isStopped else { return }
        failedToken = token
        watchdogTask?.cancel()
        let verdict = LivePlaybackDiagnosis.fromEngine(engine?.errorInfo)
        plog("failure: message=\(engineMessage ?? "none") verdict=\(verdict.map { String(describing: $0) } ?? "none") "
             + "errorInfo=\(errorSnapshot()) hadPicture=\(hadPicture) stream=\(streamSnapshot() ?? "-")")
        let providerSaidNo: Bool = {
            switch verdict {
            case .rateLimited?, .certificate?, .refused?: return true
            default: return false
            }
        }()
        switch mode {
        case .live:
            if !providerSaidNo, tryOtherFormat() { return }
        case .catchUp:
            // It was playing: pick up where it stopped.
            if hadPictureThisMode, settings.autoReconnect, reconnectAttempt < 3 {
                reconnectAttempt += 1
                reconnects += 1
                phase = .reconnecting
                let position = catchUpPosition
                plog("catch-up: resuming at \(Int(position)) s (attempt \(reconnectAttempt))")
                reconnectTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard let self, !Task.isCancelled, !self.isStopped else { return }
                    self.resumeCatchUp(at: position, isReconnect: true)
                }
                return
            }
            // Never started: some panels serve their archive only as HLS.
            if !providerSaidNo, catchUpFormat == .mpegTS, !hadPictureThisMode {
                catchUpFormat = .hls
                Self.logger.info("Catch-up didn't start as MPEG-TS; trying HLS")
                plog("catch-up didn't start as MPEG-TS: trying HLS")
                loadCurrent(isReconnect: true)
                return
            }
        }
        isDiagnosing = true
        Task { [weak self] in
            guard let self else { return }
            let problem = await self.diagnose(engineMessage: engineMessage)
            guard self.loadToken == token, !self.isStopped else { return }
            if !self.isCatchUp {
                let versions = await self.versionsAfterFailure(problem.kind)
                guard self.loadToken == token, !self.isStopped else { return }
                // Not while the app is in the background (the stream was let go).
                if self.settings.autoBackup, !self.streamClosed,
                   let next = IPTVBackupRules.automatic(versions, after: problem.kind, failures: self.failedVersions.count) {
                    self.backupNotice = IPTVBackupNotice(failed: self.channel, version: next)
                    self.play(next)
                    return
                }
                var category: IPTVCategoryChannels?
                if IPTVBackupRules.offersCategory(after: problem.kind) {
                    let source = LiveTVStoreGuideSource(accountID: self.channel.accountID)
                    category = await IPTVCategoryChannels.load(for: self.channel, from: source)
                    guard self.loadToken == token, !self.isStopped else { return }
                }
                self.backups = IPTVBackupRules.buttons(versions, playing: self.quality)
                self.categoryChannels = category
            }
            self.show(problem)
        }
    }

    /// Another Live TV stream on the account (a Multiview tile) needed this
    /// one's connection: the stream closes and says why, rather than stay
    /// open past the account's limit.
    ///
    /// The load is finished with too: a `load` still running would otherwise
    /// throw or error as the engine stops, reach `handleFailure` as this
    /// load's failure, try the other format and take the connection back.
    private func evicted(_ evictedLease: LiveTVConnectionBudget.Lease, max: Int) {
        guard lease == evictedLease else { return }
        lease = nil
        failedToken = loadToken
        loadTask?.cancel()
        reconnectTask?.cancel()
        reconnectWaiting = false
        watchdogTask?.cancel()
        plog("connection taken by another stream on the account (limit \(max))")
        show(LivePlaybackProblem(kind: .connectionLimit(max: max), isCatchUp: isCatchUp))
    }

    private func show(_ problem: LivePlaybackProblem) {
        watchdogTask?.cancel()
        // The stream is closed by now (`diagnose`); its slot is free again
        // while the explanation shows. Try again asks for a new one.
        engine?.stop(resetDisplayCriteria: false)
        releaseLease()
        isDiagnosing = false
        self.problem = problem
        phase = .failed(problem.title)
        plog("problem shown: side=\(problem.side.rawValue) kind=\(String(describing: problem.kind)) title=\(problem.title)")
        Self.logger.error("Live playback problem (\(problem.side.rawValue, privacy: .public)): \(problem.title, privacy: .public)")
    }

    /// Why it failed: the account (one `player_api` request), what the
    /// provider told the engine, then a look at the stream's first bytes.
    /// The player lets go of the stream first, so the look never needs a
    /// second connection.
    private func diagnose(engineMessage: String?) async -> LivePlaybackProblem {
        let engineVerdict = LivePlaybackDiagnosis.fromEngine(engine?.errorInfo)
        let message = engine?.errorInfo?.message ?? engineMessage
        engine?.stop(resetDisplayCriteria: false)
        let catchUp = isCatchUp
        func problem(_ kind: LivePlaybackProblem.Kind) -> LivePlaybackProblem {
            LivePlaybackProblem(kind: kind, isCatchUp: catchUp)
        }
        guard let account = LiveTVAccountStore.shared.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = LiveTVAccountStore.shared.credentials(for: account)
        else { return problem(.noAccount) }
        // The stream is looked at only when the provider's answer didn't
        // already say why; for a replay, at the standard (MPEG-TS) archive
        // address, which tells "the provider hasn't got it" from "it has,
        // and the player couldn't show it".
        var probeURL: URL?
        if engineVerdict == nil {
            let tried = catchUpFormat
            if catchUp { catchUpFormat = .mpegTS }
            probeURL = streamURL()
            catchUpFormat = tried
        }
        let userAgent = settings.userAgent
        let client = await LiveTVClientRegistry.shared.client(accountID: account.id, credentials: credentials)
        async let accountOutcome = LivePlaybackDiagnosis.checkAccount(client)
        async let probed = LivePlaybackDiagnosis.probeIfNeeded(probeURL, userAgent: userAgent)
        let (outcome, probe) = await (accountOutcome, probed)
        plog("diagnosis: account=\(String(describing: outcome)) engine=\(engineVerdict.map { String(describing: $0) } ?? "none") "
             + "probe=\(probe.map { String(describing: $0) } ?? "not needed")")
        return problem(LivePlaybackDiagnosis.verdict(account: outcome, engine: engineVerdict, probe: probe,
                                                     engineMessage: message))
    }

    /// Try again after a failure: live from the edge, a replay from where
    /// it had got to.
    func retry() {
        guard engine != nil else { return }
        plog("Try again")
        if isCatchUp, catchUpPosition > 60 {
            resumeCatchUp(at: catchUpPosition)
        } else {
            restart()
        }
    }

    /// Asks for the archive again from `position` seconds into the programme.
    private func resumeCatchUp(at position: TimeInterval, isReconnect: Bool = false) {
        guard case .catchUp(let p) = mode else { return }
        catchUpOffset = min(max(position, 0), max(p.duration - 30, 0))
        // The address is whole minutes: the position is where it really starts.
        catchUpOffset = catchUpURLStart(p).timeIntervalSince(p.start)
        catchUpPosition = max(catchUpOffset, 0)
        loadCurrent(isReconnect: isReconnect)
    }

    private func releaseLease() {
        if let lease {
            self.lease = nil
            Task { await LiveTVConnectionBudget.shared.release(lease, streamed: true) }
        }
    }

    private func bindEngine() {
        // Bound again when a stream is taken over (`takeOver`).
        cancellables.removeAll()
        guard let engine else { return }
        engine.$playbackPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in self?.apply(phase) }
            .store(in: &cancellables)
        engine.liveSourceReset
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.recoverSource() }
            .store(in: &cancellables)
        engine.$videoFormat.combineLatest(engine.$sourceVideoHeight, engine.$audioTracks, engine.$activeAudioTrackIndex)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rememberFormat() }
            .store(in: &cancellables)
        // The channel's remembered subtitles, once the stream lists them.
        engine.$subtitleTracks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tracks in self?.applySubtitlePreference(tracks) }
            .store(in: &cancellables)
        // The rate of an HLS channel is known only once AVPlayer has parsed it.
        engine.$sourceVideoFrameRate
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.phase == .playing else { return }
                self.matchFrameRate()
            }
            .store(in: &cancellables)
        // The pills: what the stream carries (`sourceVideoFormat`, not
        // `videoFormat`, which reads SDR until the TV has switched to HDR).
        // The audio pill follows the selected track's channel count.
        engine.$sourceVideoHeight.combineLatest(engine.$sourceVideoFormat, engine.$sourceVideoFrameRate)
            .combineLatest(engine.$audioTracks, engine.$activeAudioTrackIndex)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak engine] video, tracks, activeIndex in
                guard let self, let engine else { return }
                let (height, format, rate) = video
                let channels = activeIndex.flatMap { index in tracks.first(where: { $0.id == index })?.channels }
                let badges = LiveStreamBadges(width: Int(engine.sourceVideoWidth), height: Int(height),
                                              format: format, frameRate: rate, audioChannels: channels)
                if badges != self.streamBadges { self.streamBadges = badges }
            }
            .store(in: &cancellables)
    }

    /// Frame-rate matching for SDR channels. The engine already switches the
    /// TV for HDR and for every source it probes; an SDR HLS channel it hands
    /// to AVPlayer unswitched, so the player asks for the rate itself
    /// (`LiveTVDisplayCriteria`).
    ///
    /// Only for HLS: an MPEG-TS channel (the default) has had its rate
    /// written by the engine before the picture started. The player used to
    /// write its own, different criteria object on top the moment the
    /// picture appeared, and a TV that re-ran the mode switch for it froze
    /// the just-started channel under "Buffering…".
    ///
    /// And for a channel taken over from the guide's preview, whose engine
    /// was told to leave the TV alone.
    private func matchFrameRate() {
        guard let engine, settings.frameRateMatching == .auto,
              playerOwnsDisplay || Self.playerWritesRate(format: playingFormat),
              Self.playerMatchesRate(source: engine.sourceVideoFormat, hdrAllowed: Self.hdrAllowed),
              let rate = engine.sourceVideoFrameRate
        else { return }
        plog("display: asking for \(rate) Hz (SDR)")
        LiveTVDisplayCriteria.matchRate(rate)
    }

    /// The container playing now: a catch-up's own, else the live channel's.
    private var playingFormat: XtreamLiveFormat {
        if case .catchUp = mode { return catchUpFormat }
        return currentFormat
    }

    /// Whether the player writes the TV's rate for this container: only HLS,
    /// which the engine hands to AVPlayer without switching the TV.
    nonisolated static func playerWritesRate(format: XtreamLiveFormat) -> Bool {
        format == .hls
    }

    static var hdrAllowed: Bool {
        PlayerSettings.shared.hdrEnabled && AVPlayer.eligibleForHDRPlayback
    }

    /// Whether the player writes its own rate-only (SDR) request. Decided by
    /// what the stream carries, not by `videoFormat`: the engine publishes
    /// `.sdr` there until the TV confirms its HDR switch, which can be seconds
    /// after playback starts, and an SDR request written in that gap switched
    /// the TV straight back out of HDR (a second blank, then a washed-out
    /// picture). An HDR stream is left to the engine, which asks for its
    /// dynamic range and frame rate together, so the TV switches once.
    nonisolated static func playerMatchesRate(source: VideoFormat, hdrAllowed: Bool) -> Bool {
        source == .sdr || !hdrAllowed
    }

    private func apply(_ phase: PlaybackPhase) {
        let described = String(describing: phase)
        if described != lastLoggedEnginePhase {
            lastLoggedEnginePhase = described
            plog("engine phase \(described) (player \(self.phase)) after \(msSinceLoad()) ms")
        }
        // A failure on screen (or being looked into) stays until the next
        // load: the engine going idle as the stream closes doesn't clear it.
        // Closed on purpose (paused too long, background): the engine going
        // idle is not a new load starting.
        if streamClosed { return }
        // The previous load's phases, delivered after a new load began.
        if ignoresEnginePhases { return }
        var isPlaying = false
        if case .playing = phase { isPlaying = true }
        if case .failed = self.phase, !isPlaying { return }
        if isDiagnosing, !isPlaying { return }
        switch phase {
        case .idle, .loading: self.phase = .starting
        case .playing:
            if !hadPicture {
                plog("first picture after \(msSinceLoad()) ms: \(streamSnapshot() ?? "-")")
            }
            self.phase = .playing
            hadPicture = true
            hadPictureThisMode = true
            watchdogTask?.cancel()
            reconnectAttempt = 0
            matchFrameRate()
            rememberWorkingFormat()
        case .paused: self.phase = .paused
        case .seeking, .rebuffering:
            if self.phase == .playing { noteRebuffer() }
            self.phase = .buffering
        case .stalled(let reconnecting): self.phase = reconnecting ? .reconnecting : .buffering
        case .ended:
            // Start Over that has caught up with live: carry on live.
            if case .catchUp(let p) = mode, p.stop > clock() {
                goLive()
            } else {
                self.phase = .paused
            }
        case .error(let message):
            handleFailure(token: loadToken, engineMessage: message)
        }
    }

    /// The engine asked the host to renew the source (§3: reconnect-on-drop).
    /// Honours the Auto-reconnect setting; one recovery at a time, backing off
    /// 2 s, 8 s, 30 s, then gives up and says why.
    private func recoverSource() {
        // Not for a stream closed on purpose (paused too long, the app in
        // the background), a failure on screen or being looked into, or a
        // new load's wait: a reset arriving then reopened the stream in the
        // background and held a provider connection.
        if streamClosed || isStopped || isDiagnosing || ignoresEnginePhases { return }
        if case .failed = phase { return }
        guard let engine, settings.autoReconnect else {
            plog("engine asked for a new source; auto-reconnect is off")
            handleFailure(token: loadToken, engineMessage: nil)
            return
        }
        let delays: [UInt64] = [2, 8, 30]
        guard reconnectAttempt < delays.count else {
            plog("engine asked for a new source; out of retries")
            handleFailure(token: loadToken, engineMessage: nil)
            return
        }
        let delay = delays[reconnectAttempt]
        plog("engine asked for a new source: retry \(reconnectAttempt + 1) in \(delay) s")
        reconnectAttempt += 1
        reconnects += 1
        phase = .reconnecting
        reconnectTask?.cancel()
        reconnectWaiting = true
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.reconnectWaiting = false
            // Closed (background, paused too long) or stopped meanwhile.
            guard !self.isStopped, !self.streamClosed else { return }
            let recovered = engine.retryLiveSourceRecovery()
            self.plog(recovered ? "engine recovered the source itself" : "engine couldn't recover: reopening")
            if !recovered { self.loadCurrent(isReconnect: true) }
        }
    }

    // MARK: Format memory and labels

    var videoFormatLabel: String? {
        guard let engine, engine.sourceVideoHeight > 0 else { return nil }
        let height = engine.sourceVideoHeight
        let resolution = height >= 2000 ? "2160P" : height >= 1000 ? "1080P" : height >= 700 ? "720P" : "\(height)P"
        switch engine.videoFormat {
        case .sdr: return resolution
        case .hdr10: return "\(resolution) HDR10"
        case .hdr10Plus: return "\(resolution) HDR10+"
        case .dolbyVision: return "\(resolution) DOLBY VISION"
        case .hlg: return "\(resolution) HLG"
        @unknown default: return resolution
        }
    }

    var audioFormatLabel: String? {
        guard let engine, let index = engine.activeAudioTrackIndex,
              let track = engine.audioTracks.first(where: { $0.id == index }) else { return nil }
        if track.codec.lowercased().contains("truehd"), engine.loadedOptionsObjectAudioActive {
            return "TRUEHD ATMOS"
        }
        if track.isDTSX, engine.loadedOptionsObjectAudioActive {
            return "DTS:X"
        }
        let codec = Self.codecName(track.codec)
        let layout: String
        switch track.channels {
        case 1: layout = "MONO"
        case 2: layout = "STEREO"
        case 6: layout = "5.1"
        case 8: layout = "7.1"
        case 0: layout = ""
        default: layout = "\(track.channels)CH"
        }
        return [codec, layout].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func codecName(_ codec: String) -> String {
        switch codec.lowercased() {
        case "aac": return "AAC"
        case "ac3": return "DOLBY DIGITAL"
        case "eac3": return "DOLBY DIGITAL+"
        case "truehd": return "TRUEHD"
        case "dts", "dca": return "DTS"
        case "mp2", "mp3": return codec.uppercased()
        case "opus": return "OPUS"
        default: return codec.uppercased()
        }
    }

    private func rememberFormat() {
        guard engine != nil else { return }
        if let stream = streamSnapshot(), stream != lastLoggedStream {
            lastLoggedStream = stream
            plog("stream: \(stream)")
        }
        LiveTVFormatMemory.shared.remember(accountID: channel.accountID, streamID: channel.streamID,
                                           video: videoFormatLabel, audio: audioFormatLabel)
    }

    // MARK: Transport

    func togglePlayPause() {
        guard let engine else { return }
        if case .failed = phase { retry(); return }
        if streamClosed { reopenStream(); return }
        engine.togglePlayPause()
    }

    /// Zero buffer only changes how the stream starts (`loadOptions`); the
    /// player never seeks back to the live edge by itself.
    var bufferSize: LiveTVBufferSize { settings.bufferSize }

    func skip(by seconds: TimeInterval) {
        guard let engine else { return }
        // A closed live stream holds nothing to skip through: back to live.
        // (A replay's skip asks the archive again by itself.)
        if streamClosed, case .live = mode { reopenStream(); return }
        let c = engine.clock
        plog("skip \(Int(seconds)) s")
        switch mode {
        case .live:
            Task {
                guard let range = c.seekableLiveRange else { return }
                let target = min(max(c.currentTime + seconds, range.lowerBound), c.liveEdgeTime)
                await engine.seek(to: target)
            }
        case .catchUp(let p):
            // Only as far as has aired (Start Over on a programme still on).
            let aired = min(p.duration, clock().timeIntervalSince(p.start) - 20)
            let target = min(max(catchUpPosition + seconds, 0), max(aired, 0))
            let local = target - catchUpOffset
            // What the engine holds plays from memory; anything else means
            // asking the archive again from there (it can't seek by bytes).
            if local >= 0, engine.residentRanges.contains(where: { $0.contains(local) }) {
                Task { await engine.seek(to: local) }
            } else {
                resumeCatchUp(at: target)
            }
        }
    }

    /// Whether skipping forward can go anywhere: live, when behind the edge;
    /// a replay, while short of the end (or of now, for one still on air).
    var canSkipForward: Bool {
        if case .catchUp(let p) = mode {
            return catchUpPosition + 1 < min(p.duration, now.timeIntervalSince(p.start) - 20)
        }
        return secondsBehindNow > 1
    }

    /// LIVE / Go Live: restarts the live stream, so the picture is the
    /// freshest the provider has (not just the edge of what was buffered).
    /// The old connection is closed before the new one opens.
    func goLive() {
        plog("Go Live")
        mode = .live
        behindLive = 0
        resetCatchUp()
        restart()
    }

    /// Reopens the current channel (Playback Menu › Restart Stream); a
    /// replay from its start.
    func restart() {
        guard engine != nil else { return }
        plog("restart")
        // A fresh start may try the other format again if this one fails.
        formatOverride = nil
        triedOtherFormat = false
        resetCatchUp()
        Task { await loadListings() }
        loadCurrent()
    }

    private func resetCatchUp() {
        catchUpOffset = 0
        catchUpPosition = 0
        catchUpFormat = .mpegTS
        hadPictureThisMode = false
    }

    /// A channel picked in the guide overlay.
    func switchTo(_ next: IPTVChannel, lineup: [IPTVChannel], mode: LiveTVPlaybackRequest.Mode = .live) {
        // Another provider's channel (a reminder's Watch): its own listings
        // and channel numbers, not the first provider's.
        if let guide, guide.accountID != next.accountID {
            self.guide = LiveTVStoreGuideSource(accountID: next.accountID)
        }
        channel = next
        if !lineup.isEmpty { self.lineup = lineup }
        self.mode = mode
        programme = nil
        upNext = nil
        behindLive = 0
        catchUpPosition = 0
        resetChannelState()
        refreshFavourite()
        plog("switch to \(channelLabel) \(modeLabel)")
        Task { await loadListings() }
        Task { await loadPreviousChannel() }
        loadCurrent()
    }

    /// Up/Down: the next or previous channel in the current category.
    /// Previous Channel: back to the channel watched before this one (and,
    /// pressed again, forward to this one).
    func playPrevious() {
        guard let previous = previousChannel else { return }
        let lineup = self.lineup.contains { $0.streamID == previous.streamID } ? self.lineup : []
        switchTo(previous, lineup: lineup)
    }

    /// The most recent channel in Recent other than the one playing.
    func loadPreviousChannel() async {
        let current = channel
        guard let id = LiveTVAccountStore.shared.recentChannels(current.accountID).first(where: { $0 != current.streamID })
        else {
            previousChannel = nil
            return
        }
        let found = (try? await IPTVStore.shared.channels(accountID: current.accountID, streamIDs: [id]))?.first
        // Another channel may have started meanwhile; its own load sets this.
        guard channel.streamID == current.streamID else { return }
        previousChannel = found
    }

    func zap(_ delta: Int) {
        // By account too: a backup from another provider can share a number.
        guard !lineup.isEmpty,
              let index = lineup.firstIndex(where: { IPTVChannelVersion.id($0) == IPTVChannelVersion.id(channel) })
        else { return }
        let next = (index + delta + lineup.count) % lineup.count
        switchTo(lineup[next], lineup: lineup)
    }

    // MARK: Versions of the channel

    /// The quality the playing channel's name promises.
    var quality: IPTVChannelQuality? { IPTVChannelVersions.parse(channel.name).quality }

    /// The same channel in other qualities or from other providers, within its
    /// category (Playback Menu).
    func otherVersions() async -> [IPTVChannelVersion] {
        guard engine != nil, !isCatchUp else { return [] }
        return await IPTVChannelVersions.others(for: channel)
    }

    /// Notes the failure and finds what could be tried instead.
    private func versionsAfterFailure(_ kind: LivePlaybackProblem.Kind) async -> [IPTVChannelVersion] {
        let at = clock()
        failedVersions = failedVersions.filter { at.timeIntervalSince($0.value) < IPTVBackupRules.failureMemory }
        failedVersions[IPTVChannelVersion.id(channel)] = at
        let versions = IPTVBackupRules.offered(await IPTVChannelVersions.others(for: channel), after: kind)
            .filter { failedVersions[$0.id] == nil }
        plog("backup channels: \(versions.count) to try, \(failedVersions.count) failed lately")
        return versions
    }

    /// Plays another version in this channel's place; Up and Down go on from there.
    func play(_ version: IPTVChannelVersion) {
        let failed = failedVersions
        plog("version: \(version.quality?.label ?? "unnamed quality") otherProvider=\(version.providerName != nil)")
        switchTo(version.channel, lineup: IPTVBackupRules.lineup(lineup, replacing: channel, with: version.channel))
        // Still the viewer's one pick: what failed for it stays known.
        failedVersions = failed
    }

    // MARK: Format fallback

    /// The container this load asks for: the one that worked last on the
    /// channel, or the other one while trying it, else the setting's.
    var currentFormat: XtreamLiveFormat {
        if let formatOverride { return formatOverride }
        if let remembered = channelPrefs.format.flatMap(XtreamLiveFormat.init(rawValue:)) { return remembered }
        return settings.streamFormat
    }

    /// A live channel that failed in one container is tried once in the
    /// other before the error shows. True when that retry started.
    private func tryOtherFormat() -> Bool {
        guard engine != nil, case .live = mode, !triedOtherFormat else { return false }
        triedOtherFormat = true
        formatOverride = currentFormat == .hls ? .mpegTS : .hls
        Self.logger.info("Live channel failed; trying the other stream format")
        plog("trying the other format: \(formatOverride?.rawValue ?? "?")")
        loadCurrent(isReconnect: true)
        return true
    }

    /// The fallback played: remember it for the channel, so it opens in that
    /// format straight away next time.
    private func rememberWorkingFormat() {
        guard let formatOverride else { return }
        plog("\(formatOverride.rawValue) worked: remembered for the channel")
        LiveTVChannelPrefs.shared.update(accountID: channel.accountID, streamID: channel.streamID) {
            $0.format = formatOverride == settings.streamFormat ? nil : formatOverride.rawValue
        }
    }

    // MARK: Stream health

    private func noteRebuffer() {
        let at = clock()
        rebuffers.append(at)
        rebuffers.removeAll { at.timeIntervalSince($0) > Self.healthWindow }
        plog("rebuffer (\(rebuffers.count) in \(Int(Self.healthWindow)) s) \(statsSnapshot() ?? "")")
        if rebuffers.count >= Self.healthRebuffers, !healthWarning {
            healthWarning = true
            plog("health warning shown")
        }
    }

    /// The format other than the one playing (the health fix offers it).
    var otherFormat: XtreamLiveFormat { currentFormat == .hls ? .mpegTS : .hls }

    /// Health fix: play this channel in the other container from now on.
    func switchFormat() {
        setFormat(otherFormat)
    }

    /// Playback Menu › Stream format: play this channel as `format` from now
    /// on (remembered for the channel; the setting's own format clears it).
    func setFormat(_ format: XtreamLiveFormat) {
        guard case .live = mode else { return }
        // Already playing it, and not as a fallback attempt: nothing to do.
        if format == currentFormat, formatOverride == nil { return }
        LiveTVChannelPrefs.shared.update(accountID: channel.accountID, streamID: channel.streamID) {
            $0.format = format == settings.streamFormat ? nil : format.rawValue
        }
        plog("format set to \(format.rawValue)")
        formatOverride = nil
        healthWarning = false
        rebuffers = []
        restart()
    }

    /// Health fix: the larger buffer (Settings › Playback › Buffer size).
    func useLargerBuffer() {
        // Zero → Normal, Normal → Large.
        settings.bufferSize = settings.bufferSize == .zero ? .normal : .large
        plog("buffer size raised to \(settings.bufferSize.rawValue)")
        healthWarning = false
        rebuffers = []
        restart()
    }

    func dismissHealthWarning() {
        healthWarning = false
        rebuffers = []
    }

    /// Called every tick: playing steadily for `healthSettle` seconds since
    /// the last rebuffer ends the warning (it used to stay until dismissed).
    func clearHealthWarningIfSettled() {
        guard healthWarning, phase == .playing,
              let last = rebuffers.last, clock().timeIntervalSince(last) >= Self.healthSettle
        else { return }
        healthWarning = false
        rebuffers = []
    }

    /// Tests: a rebuffer while playing, as the engine reports it.
    func noteRebufferForTesting() { noteRebuffer() }

    /// A new channel starts with a clean slate.
    private func resetChannelState() {
        formatOverride = nil
        triedOtherFormat = false
        subtitlePrefApplied = false
        healthWarning = false
        rebuffers = []
        failedVersions = [:]
        resetCatchUp()
    }

    // MARK: Audio and subtitles per channel

    private var channelPrefs: LiveTVChannelPrefs.Entry {
        LiveTVChannelPrefs.shared.entry(accountID: channel.accountID, streamID: channel.streamID)
    }

    /// The channel's remembered audio language first, then the setting's.
    private static func audioLanguagePreference(_ channel: IPTVChannel, settings: IPTVSettings) -> [String] {
        let prefs = LiveTVChannelPrefs.shared.entry(accountID: channel.accountID, streamID: channel.streamID)
        var languages: [String] = []
        if let remembered = prefs.audioLanguage { languages.append(remembered) }
        if let preferred = settings.preferredAudioLanguage, !languages.contains(preferred) { languages.append(preferred) }
        return languages
    }

    /// Playback Menu: an audio track, remembered for the channel.
    func pickAudio(_ track: TrackInfo) {
        engine?.selectAudioTrack(index: track.id)
        guard let language = track.language, !language.isEmpty else { return }
        LiveTVChannelPrefs.shared.update(accountID: channel.accountID, streamID: channel.streamID) {
            $0.audioLanguage = language
        }
    }

    /// Playback Menu: a subtitle track (nil = off), remembered for the channel.
    func pickSubtitle(_ track: TrackInfo?) {
        if let track { engine?.selectSubtitleTrack(index: track.id) } else { engine?.clearSubtitle() }
        let value = track.map { $0.language ?? "" } ?? LiveTVChannelPrefs.subtitlesOff
        LiveTVChannelPrefs.shared.update(accountID: channel.accountID, streamID: channel.streamID) {
            $0.subtitleLanguage = value.isEmpty ? nil : value
        }
    }

    /// Turns on the channel's remembered subtitles once the stream lists them.
    private func applySubtitlePreference(_ tracks: [TrackInfo]) {
        guard !subtitlePrefApplied, let engine, !tracks.isEmpty,
              let language = channelPrefs.subtitleLanguage, language != LiveTVChannelPrefs.subtitlesOff
        else { return }
        subtitlePrefApplied = true
        if let track = tracks.first(where: { $0.language?.lowercased() == language.lowercased() }) {
            engine.selectSubtitleTrack(index: track.id)
        }
    }

    // MARK: Sleep timer

    /// Stops playback after `minutes`, or at the end of the programme on
    /// now (`atProgrammeEnd`); nil minutes turns the timer off.
    func setSleepTimer(minutes: Int?, atProgrammeEnd: Bool = false) {
        if atProgrammeEnd, let programme {
            sleepAt = programme.stop
            sleepChoice = -1
        } else if let minutes {
            sleepAt = clock().addingTimeInterval(TimeInterval(minutes) * 60)
            sleepChoice = minutes
        } else {
            sleepAt = nil
            sleepChoice = 0
        }
    }

    /// The Playback Menu's ticked sleep choice: 0 off, -1 end of programme,
    /// else minutes.
    private(set) var sleepChoice = 0

    // MARK: Number pad

    /// Tunes to the channel with this number: the one in the current lineup
    /// first (the numbers the guide shows), else any channel of the account.
    /// False when there is none.
    func tune(number: Int) async -> Bool {
        if let match = lineup.first(where: { $0.number == number }) {
            if match.streamID != channel.streamID { switchTo(match, lineup: lineup) }
            return true
        }
        guard let found = await guide?.channel(number: number) else { return false }
        switchTo(found, lineup: [])
        return true
    }

    // MARK: Demo

    /// Demo mode (screenshots): sets what the engine would report.
    func setDemoState(behind: TimeInterval, programme: LiveTVProgramme?, upNext: LiveTVProgramme?,
                      samples: [Double], paused: Bool = false) {
        behindLive = behind
        // The stats HUD's demo stream: 1920×1080, 50 fps, SDR, 5.1.
        streamBadges = LiveStreamBadges(resolution: .fhd, fps: 50, audio: .surround51)
        self.programme = programme
        self.upNext = upNext
        rewindFloor = programme?.start
        self.samples = samples.map { LiveTVStatsSample(bitrateMbps: $0) }
        phase = paused ? .paused : .playing
        now = clock()
    }
}

extension AetherEngine {
    /// Whether this session renders object audio (TrueHD Atmos or DTS:X heights as APAC).
    var loadedOptionsObjectAudioActive: Bool {
        audioDelivery == .decoded && AetherObjectAudioPolicy.isAvailable && IPTVSettings.shared.trueHDAtmos
    }
}
#endif
