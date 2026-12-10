#if os(tvOS)
import AetherEngine
import Combine
import Foundation
import Observation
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
    var channel: LiveTVChannel
    /// The channels Up/Down zaps through (the current category).
    var lineup: [LiveTVChannel]
    var mode: Mode
    /// Opens in Multiview with this channel (the guide's Add to Multiview).
    var startsInMultiview = false
    /// More pictures for that Multiview (Sports' Watch all live).
    var multiviewExtras: [LiveTVChannel] = []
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

    private(set) var channel: LiveTVChannel
    private(set) var lineup: [LiveTVChannel]
    private(set) var mode: LiveTVPlaybackRequest.Mode
    /// The channel watched before this one (Previous Channel), from Recent.
    private(set) var previousChannel: LiveTVChannel?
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

    // HUD
    private(set) var samples: [LiveTVStatsSample] = []
    private(set) var startedAt: Date
    private(set) var reconnects = 0

    @ObservationIgnored let engine: AetherEngine?
    /// The playing channel's account's guide (follows a switch to another account).
    @ObservationIgnored private var guide: LiveTVGuideSource?
    @ObservationIgnored private let settings: LiveTVSettings
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var lease: LiveTVConnectionBudget.Lease?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectAttempt = 0
    /// The wait before a reconnect: cancelled by a new load, a channel
    /// change and closing, so it can't reopen a stream nobody is watching.
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?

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
    init(request: LiveTVPlaybackRequest, engine: AetherEngine?, guide: LiveTVGuideSource?,
         settings: LiveTVSettings = .shared, clock: @escaping () -> Date = { Date() }) {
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

    var canSkipForward: Bool { secondsBehindNow > 1 }

    // MARK: Lifecycle

    func start() {
        isStopped = false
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
        loadCurrent()
    }

    /// Closes the stream. `keepDisplayMode`: Multiview takes over and
    /// decides the TV's mode, so it isn't handed back to the menu's first.
    /// Only the first call does anything (the view's disappearance calls it
    /// again).
    func stop(keepDisplayMode: Bool = false) {
        guard !isStopped else { return }
        isStopped = true
        tickTask?.cancel()
        loadTask?.cancel()
        reconnectTask?.cancel()
        engine?.stop(resetDisplayCriteria: !keepDisplayMode)
        if !keepDisplayMode { LiveTVDisplayCriteria.release() }
        releaseLease()
    }

    @ObservationIgnored private var isStopped = false

    private func tick() {
        now = clock()
        if let engine {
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
                catchUpPosition = c.currentTime
                rewindFloor = p.start
            }
            samples.append(LiveTVStatsSample(bitrateMbps: engine.liveTelemetry?.instantBitrateMbps))
        }
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }
        if let programme, playheadTime >= programme.stop { Task { await loadListings() } }
        clearHealthWarningIfSettled()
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
            return XtreamEndpoint.timeshift(
                streamID: channel.streamID, start: p.start,
                durationMinutes: Int((p.duration / 60).rounded(.up)),
                serverTimeZone: serverTimeZone()
            ).url(for: credentials)
        }
    }

    private var cachedTimeZone: TimeZone?
    private func serverTimeZone() -> TimeZone {
        cachedTimeZone ?? TimeZone(identifier: "UTC")!
    }

    private func loadOptions() -> LoadOptions {
        var headers = ["User-Agent": settings.userAgent]
        headers["Accept"] = "*/*"
        let isLive: Bool
        if case .live = mode { isLive = true } else { isLive = false }
        var options = LoadOptions(
            httpHeaders: headers,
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
            liveJoinProfile: settings.largeBuffer ? .standard : .fastZap,
            liveEdgeCushionSeconds: isLive && settings.networkBufferSeconds > 0 ? Double(settings.networkBufferSeconds) : nil,
            preferredAudioLanguages: audioLanguagePreference(),
            autoplay: true,
            deinterlaceMode: settings.deinterlacing == .software ? .software : AetherLoadSpec.defaultDeinterlaceMode,
            deinterlaceFieldRate: AetherLoadSpec.defaultDeinterlaceFieldRate
        )
        // Frame-rate matching off: the engine writes no display criteria, so
        // the TV stays in the menu's mode and zapping never blanks it.
        if settings.frameRateMatching == .off { options.displayCriteriaOwner = .host }
        if case .catchUp(let p) = mode {
            options.declaredDurationSeconds = p.duration
        }
        return options
    }

    /// Opens the current channel. A reconnect keeps its retry count, so the
    /// 2 s, 8 s, 30 s backoff still ends; anything else starts afresh.
    private func loadCurrent(isReconnect: Bool = false) {
        guard let engine, !isStopped else { return }
        loadTask?.cancel()
        reconnectTask?.cancel()
        phase = .starting
        if !isReconnect { reconnectAttempt = 0 }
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
            if let previousLease { await LiveTVConnectionBudget.shared.release(previousLease) }
            guard let self else { return }
            let status = try? await LiveTVStore.shared.status(for: channel.accountID)
            // Replaced meanwhile (a fast zap): the newer load owns the engine.
            guard !Task.isCancelled else { return }
            if let status {
                self.cachedTimeZone = status.serverTimeZone.flatMap(TimeZone.init(identifier:))
            }
            guard let url = self.streamURL() else {
                self.phase = .failed(LiveTVText.string("livetv.player.noAccount", "This channel's account is missing."))
                return
            }
            let lease = await LiveTVConnectionBudget.shared.acquire(
                accountID: channel.accountID, streamID: channel.streamID, maxConnections: status?.maxConnections
            ) { _ in }
            // Replaced while waiting for the slot: hand it straight back
            // rather than overwrite the newer load's lease.
            guard !Task.isCancelled else {
                await LiveTVConnectionBudget.shared.release(lease)
                return
            }
            self.lease = lease
            await LiveTVSyncService.shared.streamStarting()
            defer { Task { await LiveTVSyncService.shared.streamStartFinished() } }
            guard !Task.isCancelled else { return }
            do {
                try await engine.load(url: url, options: self.loadOptions())
                self.startedAt = Date()
                self.samples = []
                if case .live = self.mode {
                    self.settings.setLastChannel(channel.streamID, accountID: channel.accountID)
                    LiveTVAccountStore.shared.noteWatched(channel.streamID, accountID: channel.accountID)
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
                if self.tryOtherFormat() { return }
                self.phase = .failed(await self.failureMessage())
            }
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

    private func releaseLease() {
        if let lease {
            self.lease = nil
            Task { await LiveTVConnectionBudget.shared.release(lease) }
        }
    }

    private func bindEngine() {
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
    }

    /// Frame-rate matching for SDR channels. The engine already switches the
    /// TV for HDR and for every source it probes; an SDR HLS channel it hands
    /// to AVPlayer unswitched, so the player asks for the rate itself
    /// (`LiveTVDisplayCriteria`). Asking again for the rate already in place
    /// changes nothing on the TV.
    private func matchFrameRate() {
        guard let engine, settings.frameRateMatching == .auto, engine.videoFormat == .sdr,
              let rate = engine.sourceVideoFrameRate
        else { return }
        LiveTVDisplayCriteria.matchRate(rate)
    }

    private func apply(_ phase: PlaybackPhase) {
        switch phase {
        case .idle, .loading: self.phase = .starting
        case .playing:
            self.phase = .playing
            reconnectAttempt = 0
            matchFrameRate()
            rememberWorkingFormat()
        case .paused: self.phase = .paused
        case .seeking, .rebuffering:
            if self.phase == .playing { noteRebuffer() }
            self.phase = .buffering
        case .stalled(let reconnecting): self.phase = reconnecting ? .reconnecting : .buffering
        case .ended: self.phase = .paused
        case .error(let message):
            if !tryOtherFormat() { self.phase = .failed(message) }
        }
    }

    /// The engine asked the host to renew the source (§3: reconnect-on-drop).
    /// Honours the Auto-reconnect setting; one recovery at a time, backing off
    /// 2 s, 8 s, 30 s, then gives up and shows the error.
    private func recoverSource() {
        guard let engine, settings.autoReconnect else {
            phase = .failed(LiveTVText.string("livetv.player.lost", "The channel stopped. Press Play to try again."))
            return
        }
        let delays: [UInt64] = [2, 8, 30]
        guard reconnectAttempt < delays.count else {
            phase = .failed(LiveTVText.string("livetv.player.lost", "The channel stopped. Press Play to try again."))
            return
        }
        let delay = delays[reconnectAttempt]
        reconnectAttempt += 1
        reconnects += 1
        phase = .reconnecting
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard let self, !Task.isCancelled, !self.isStopped else { return }
            if !engine.retryLiveSourceRecovery() { self.loadCurrent(isReconnect: true) }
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
        LiveTVFormatMemory.shared.remember(accountID: channel.accountID, streamID: channel.streamID,
                                           video: videoFormatLabel, audio: audioFormatLabel)
    }

    // MARK: Transport

    func togglePlayPause() {
        guard let engine else { return }
        if case .failed = phase { loadCurrent(); return }
        engine.togglePlayPause()
    }

    func skip(by seconds: TimeInterval) {
        guard let engine else { return }
        let c = engine.clock
        Task {
            switch mode {
            case .live:
                guard let range = c.seekableLiveRange else { return }
                let target = min(max(c.currentTime + seconds, range.lowerBound), c.liveEdgeTime)
                await engine.seek(to: target)
            case .catchUp:
                await engine.seek(to: max(c.currentTime + seconds, 0))
            }
        }
    }

    /// LIVE / Go Live: restarts the live stream, so the picture is the
    /// freshest the provider has (not just the edge of what was buffered).
    /// The old connection is closed before the new one opens.
    func goLive() {
        mode = .live
        behindLive = 0
        restart()
    }

    /// Reopens the current channel (Playback Menu › Restart Stream).
    func restart() {
        guard engine != nil else { return }
        // A fresh start may try the other format again if this one fails.
        formatOverride = nil
        triedOtherFormat = false
        Task { await loadListings() }
        loadCurrent()
    }

    /// A channel picked in the guide overlay.
    func switchTo(_ next: LiveTVChannel, lineup: [LiveTVChannel], mode: LiveTVPlaybackRequest.Mode = .live) {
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
        let found = (try? await LiveTVStore.shared.channels(accountID: current.accountID, streamIDs: [id]))?.first
        // Another channel may have started meanwhile; its own load sets this.
        guard channel.streamID == current.streamID else { return }
        previousChannel = found
    }

    func zap(_ delta: Int) {
        guard !lineup.isEmpty, let index = lineup.firstIndex(where: { $0.streamID == channel.streamID }) else { return }
        let next = (index + delta + lineup.count) % lineup.count
        switchTo(lineup[next], lineup: lineup)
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
        loadCurrent(isReconnect: true)
        return true
    }

    /// The fallback played: remember it for the channel, so it opens in that
    /// format straight away next time.
    private func rememberWorkingFormat() {
        guard let formatOverride else { return }
        LiveTVChannelPrefs.shared.update(accountID: channel.accountID, streamID: channel.streamID) {
            $0.format = formatOverride == settings.streamFormat ? nil : formatOverride.rawValue
        }
    }

    /// The error to show once both formats failed: the provider's connection
    /// limit when that is what stopped it (one account request, only here).
    private func failureMessage() async -> String {
        let generic = LiveTVText.string("livetv.player.failed", "This channel can't be played right now.")
        guard let account = LiveTVAccountStore.shared.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = LiveTVAccountStore.shared.credentials(for: account)
        else { return generic }
        let client = await LiveTVClientRegistry.shared.client(accountID: account.id, credentials: credentials)
        guard let info = try? await client.accountInfo(),
              let active = info.userInfo.activeConnections, let max = info.userInfo.maxConnections,
              max > 0, active >= max
        else { return generic }
        return LiveTVText.string("livetv.player.connectionLimit",
                                 "Your provider allows \(max) stream(s) at once and all are in use. Stop another device and try again.")
    }

    // MARK: Stream health

    private func noteRebuffer() {
        let at = clock()
        rebuffers.append(at)
        rebuffers.removeAll { at.timeIntervalSince($0) > Self.healthWindow }
        if rebuffers.count >= Self.healthRebuffers { healthWarning = true }
    }

    /// The format other than the one playing (the health fix offers it).
    var otherFormat: XtreamLiveFormat { currentFormat == .hls ? .mpegTS : .hls }

    /// Health fix: play this channel in the other container from now on.
    func switchFormat() {
        let next = otherFormat
        LiveTVChannelPrefs.shared.update(accountID: channel.accountID, streamID: channel.streamID) {
            $0.format = next == settings.streamFormat ? nil : next.rawValue
        }
        formatOverride = nil
        healthWarning = false
        rebuffers = []
        restart()
    }

    /// Health fix: the larger buffer (Settings › Playback › Buffer size).
    func useLargerBuffer() {
        settings.largeBuffer = true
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
    }

    // MARK: Audio and subtitles per channel

    private var channelPrefs: LiveTVChannelPrefs.Entry {
        LiveTVChannelPrefs.shared.entry(accountID: channel.accountID, streamID: channel.streamID)
    }

    /// The channel's remembered audio language first, then the setting's.
    private func audioLanguagePreference() -> [String] {
        var languages: [String] = []
        if let remembered = channelPrefs.audioLanguage { languages.append(remembered) }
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
        self.programme = programme
        self.upNext = upNext
        rewindFloor = programme?.start
        self.samples = samples.map { LiveTVStatsSample(bitrateMbps: $0) }
        phase = paused ? .paused : .playing
        now = clock()
    }
}

private extension AetherEngine {
    /// Whether this session renders object audio (TrueHD Atmos as APAC).
    var loadedOptionsObjectAudioActive: Bool {
        audioDelivery == .decoded && AetherObjectAudioPolicy.isAvailable && LiveTVSettings.shared.trueHDAtmos
    }
}
#endif
