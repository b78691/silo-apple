#if os(tvOS)
import AetherEngine
import AVFoundation
import Combine
import Foundation
import Observation
import UIKit
import os

/// The live address of a channel: its account's credentials and the
/// container that last worked on it (else the setting's).
enum LiveTVLiveStream {
    static func url(for channel: LiveTVChannel, settings: LiveTVSettings = .shared) -> URL? {
        guard let account = LiveTVAccountStore.shared.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = LiveTVAccountStore.shared.credentials(for: account)
        else { return nil }
        let format = LiveTVChannelPrefs.shared.entry(accountID: channel.accountID, streamID: channel.streamID).format
            .flatMap(XtreamLiveFormat.init(rawValue:)) ?? settings.streamFormat
        return XtreamEndpoint.liveStream(streamID: channel.streamID, format: format).url(for: credentials)
    }
}

/// A saved Multiview set ("Saturday football"): its channels in their
/// places, the layout, the big picture and the one heard.
struct LiveTVMultiviewSet: Codable, Equatable, Identifiable, Sendable {
    struct Ref: Codable, Equatable, Sendable {
        var accountID: String
        var streamID: Int
    }

    var id: String
    var name: String
    var channels: [Ref]
    var layout: String
    var mainIndex: Int?
    var soundIndex: Int?
    /// Each channel's size in per cent, when the sizes were changed (nil in
    /// sets saved before they could be, and with the layout's own sizes).
    var sizes: [Int]? = nil
}

/// One picture in Multiview: a channel, its own engine, and what it plays.
@MainActor
@Observable
final class LiveTVMultiviewTile: Identifiable {
    let id = UUID()
    fileprivate(set) var channel: LiveTVChannel
    /// The programme airing now (from the cache).
    fileprivate(set) var programme: LiveTVProgramme?
    /// The first frame is up.
    fileprivate(set) var isPlaying = false
    /// The channel couldn't be played; shown on the tile.
    fileprivate(set) var failure: String?
    /// The source's own rate, dynamic range and height, once known.
    fileprivate(set) var frameRate: Double?
    fileprivate(set) var sourceFormat: VideoFormat = .sdr
    fileprivate(set) var sourceHeight: Int32 = 0

    @ObservationIgnored let engine: AetherEngine
    @ObservationIgnored fileprivate var lease: LiveTVConnectionBudget.Lease?
    @ObservationIgnored fileprivate var loadTask: Task<Void, Never>?
    @ObservationIgnored fileprivate var watchers: Set<AnyCancellable> = []

    fileprivate init(channel: LiveTVChannel, engine: AetherEngine) {
        self.channel = channel
        self.engine = engine
    }

    /// A 2160-line source, or one last seen as 4K on this channel.
    var isUHD: Bool {
        if sourceHeight > 0 { return sourceHeight >= 2000 }
        return LiveTVFormatMemory.shared.format(accountID: channel.accountID, streamID: channel.streamID)
            .video?.hasPrefix("2160") == true
    }
}

/// Multiview: up to four live channels at once, from any of the accounts.
///
/// The picture with the white outline (`selectedID`) is the one heard, and
/// once the outline has rested on it for `modeDelay` the TV takes its frame
/// rate and dynamic range, unless the TV is already in that mode. The other
/// pictures play muted. Every engine leaves the TV's mode to this model (the
/// app owns the display criteria), so loading a picture never switches it.
///
/// Each picture holds one of its account's connections, through the
/// connection budget; a channel isn't added when its account has none free.
@MainActor
@Observable
final class LiveTVMultiviewModel {
    enum Layout: String { case grid, focus }

    /// Why a channel can't be added, shown as a notice.
    enum Refusal: Equatable {
        case full, alreadyShown, providerFull(String), tooManyUHD
    }

    static let capacity = 4
    static let maxUHD = 2
    /// How long the outline rests on a picture before the TV takes its mode.
    static let modeDelay: UInt64 = 1_500_000_000

    private(set) var tiles: [LiveTVMultiviewTile] = []
    /// The picture with the white outline: its sound plays.
    private(set) var selectedID: UUID?
    /// Another layout starts from its own sizes.
    var layout: Layout = .grid { didSet { if layout != oldValue { resetSizes() } } }
    /// The sizes the viewer gave the pictures, as a share of their size in
    /// the layout (see `LiveTVMultiviewSizing`). Empty: the layout's own.
    private(set) var sizes: [UUID: Double] = [:]
    /// The big picture in the focus layout.
    private(set) var mainID: UUID?
    /// Connections each account allows (`user_info.max_connections`).
    private(set) var maxConnections: [String: Int] = [:]

    @ObservationIgnored private let settings: LiveTVSettings
    @ObservationIgnored private var modeTask: Task<Void, Never>?
    @ObservationIgnored private var suspended = false
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Multiview")

    /// Closed because the app went to the background (not for full screen).
    @ObservationIgnored private var backgroundSuspended = false
    @ObservationIgnored private var lifecycle: Set<AnyCancellable> = []

    init(settings: LiveTVSettings = .shared) {
        self.settings = settings
        // The app keeps running in the background (the audio background
        // mode), so the pictures would keep every provider connection open
        // after Home or TV. They close there and come back on return.
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.enterBackground() }
            .store(in: &lifecycle)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.enterForeground() }
            .store(in: &lifecycle)
    }

    private func enterBackground() {
        guard !suspended, !tiles.isEmpty else { return }
        backgroundSuspended = true
        suspend()
    }

    private func enterForeground() {
        guard backgroundSuspended else { return }
        backgroundSuspended = false
        resume()
    }

    var selected: LiveTVMultiviewTile? { tiles.first { $0.id == selectedID } }
    var isFull: Bool { tiles.count >= Self.capacity }

    func inUse(accountID: String) -> Int { tiles.filter { $0.channel.accountID == accountID }.count }

    func isShown(_ channel: LiveTVChannel) -> Bool {
        tiles.contains { $0.channel.accountID == channel.accountID && $0.channel.streamID == channel.streamID }
    }

    /// Reads each account's connection limit once (local cache).
    func loadLimits() async {
        for account in LiveTVAccountStore.shared.accounts where maxConnections[account.id] == nil {
            if let max = (try? await LiveTVStore.shared.status(for: account.id))?.maxConnections {
                maxConnections[account.id] = max
            }
        }
    }

    /// Why `channel` can't go in (replacing `tile`, if given), or nil.
    func refusal(for channel: LiveTVChannel, replacing tile: LiveTVMultiviewTile? = nil) -> Refusal? {
        if isShown(channel) { return .alreadyShown }
        if tile == nil, isFull { return .full }
        let sameAccount = tile?.channel.accountID == channel.accountID
        if let max = maxConnections[channel.accountID], inUse(accountID: channel.accountID) - (sameAccount ? 1 : 0) >= max {
            let name = LiveTVAccountStore.shared.accounts.first { $0.id == channel.accountID }?.name ?? ""
            return .providerFull(name)
        }
        let uhd = tiles.filter { $0.id != tile?.id && $0.isUHD }.count
        let incoming = LiveTVFormatMemory.shared.format(accountID: channel.accountID, streamID: channel.streamID)
            .video?.hasPrefix("2160") == true
        if incoming, uhd >= Self.maxUHD { return .tooManyUHD }
        return nil
    }

    // MARK: Pictures

    /// Adds a picture for `channel` (selected when it is the first).
    @discardableResult
    func add(_ channel: LiveTVChannel) -> LiveTVMultiviewTile? {
        guard refusal(for: channel) == nil, let engine = try? AetherEngine() else { return nil }
        LiveTVGuidePreview.stopActive()
        let tile = LiveTVMultiviewTile(channel: channel, engine: engine)
        // Among pictures of chosen sizes a new one starts as small as the
        // smallest, and they make room for it.
        let smallest = sizes.values.min()
        tiles.append(tile)
        if selectedID == nil { select(tile.id) }
        if mainID == nil { mainID = tile.id }
        if let smallest { sizes[tile.id] = smallest; refit() }
        watch(tile)
        start(tile)
        return tile
    }

    /// Puts `channel` in `tile`'s place (Change channel).
    func replace(_ tile: LiveTVMultiviewTile, with channel: LiveTVChannel) {
        guard refusal(for: channel, replacing: tile) == nil else { return }
        close(tile)
        tile.channel = channel
        tile.programme = nil
        tile.failure = nil
        tile.frameRate = nil
        tile.sourceFormat = .sdr
        tile.sourceHeight = 0
        start(tile)
        if tile.id == selectedID { applyAudio(); scheduleMode() }
    }

    func remove(_ tile: LiveTVMultiviewTile) {
        close(tile)
        tile.watchers.removeAll()
        tiles.removeAll { $0.id == tile.id }
        sizes[tile.id] = nil
        if mainID == tile.id {
            mainID = tiles.first?.id
            // Another picture is the big one now: its size meant something else.
            if layout == .focus { resetSizes() }
        }
        if tiles.count < 2 { resetSizes() } else { refit() }
        if selectedID == tile.id { select(tiles.first?.id) }
    }

    func makeMain(_ tile: LiveTVMultiviewTile) {
        if mainID != tile.id { resetSizes() }
        mainID = tile.id
        layout = .focus
    }

    // MARK: Sizes

    var hasCustomSizes: Bool { !sizes.isEmpty }

    /// The pictures' sizes as they stand, for working out where they go.
    var sizing: LiveTVMultiviewSizing {
        LiveTVMultiviewSizing(
            scales: tiles.map { sizes[$0.id] ?? 1 },
            mainIndex: layout == .focus && tiles.count >= 2 ? tiles.firstIndex { $0.id == mainID } : nil,
            hasEmpty: !isFull
        )
    }

    /// The picture's size in per cent of its size in the layout.
    func percent(_ id: UUID) -> Int { Int(((sizes[id] ?? 1) * 100).rounded()) }

    /// Makes a picture ten per cent bigger or smaller, the others giving or
    /// taking the room. False: it is as big, or as small, as it goes.
    @discardableResult
    func resize(_ id: UUID, bigger: Bool) -> Bool {
        guard let scales = resized(id, bigger: bigger) else { return false }
        setSizes(scales)
        return true
    }

    func canResize(_ id: UUID, bigger: Bool) -> Bool { resized(id, bigger: bigger) != nil }

    /// Back to the layout's own sizes.
    func resetSizes() {
        if !sizes.isEmpty { sizes = [:] }
    }

    private func resized(_ id: UUID, bigger: Bool) -> [Double]? {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return nil }
        return sizing.resized(index, by: bigger ? LiveTVMultiviewSizing.step : -LiveTVMultiviewSizing.step)
    }

    private func setSizes(_ scales: [Double]) {
        sizes = Dictionary(uniqueKeysWithValues: zip(tiles.map(\.id), scales))
    }

    /// Brings chosen sizes down together if a change left no room for them.
    private func refit() {
        if hasCustomSizes { setSizes(sizing.fitted()) }
    }

    /// Two pictures change places (holding a picture and pressing an arrow).
    /// In the focus layout the big place stays big: whichever moves into it
    /// becomes the big picture. Chosen sizes belong to the places, too.
    func swap(_ a: UUID, _ b: UUID) {
        guard let i = tiles.firstIndex(where: { $0.id == a }), let j = tiles.firstIndex(where: { $0.id == b }) else { return }
        tiles.swapAt(i, j)
        if mainID == a { mainID = b } else if mainID == b { mainID = a }
        if hasCustomSizes { (sizes[a], sizes[b]) = (sizes[b], sizes[a]) }
    }

    // MARK: Saved sets

    /// The pictures as they are now, as a set to save.
    func currentSet(named name: String) -> LiveTVMultiviewSet {
        LiveTVMultiviewSet(
            id: UUID().uuidString, name: name,
            channels: tiles.map { LiveTVMultiviewSet.Ref(accountID: $0.channel.accountID, streamID: $0.channel.streamID) },
            layout: layout.rawValue,
            mainIndex: tiles.firstIndex { $0.id == mainID },
            soundIndex: tiles.firstIndex { $0.id == selectedID },
            sizes: hasCustomSizes ? tiles.map { percent($0.id) } : nil
        )
    }

    /// Why `set` can't open: more pictures than an account's connections.
    func setRefusal(_ set: LiveTVMultiviewSet) -> String? {
        let needed = Dictionary(grouping: set.channels, by: \.accountID).mapValues(\.count)
        for (accountID, count) in needed {
            if let max = maxConnections[accountID], count > max {
                let name = LiveTVAccountStore.shared.accounts.first { $0.id == accountID }?.name ?? ""
                return LiveTVText.string("livetv.mv.setTooBig", "This set needs \(count) connections; \(name) allows \(max).")
            }
        }
        return nil
    }

    /// Replaces the pictures with `set`'s channels, in its places, with its
    /// layout, sizes and sound. Returns how many couldn't be opened.
    @discardableResult
    func open(_ set: LiveTVMultiviewSet, channels: [LiveTVChannel]) -> Int {
        tiles.forEach { remove($0) }
        var missed = 0
        var opened: [Int: UUID] = [:]
        for (index, ref) in set.channels.enumerated() {
            guard let channel = channels.first(where: { $0.accountID == ref.accountID && $0.streamID == ref.streamID }),
                  let tile = add(channel)
            else { missed += 1; continue }
            opened[index] = tile.id
        }
        layout = Layout(rawValue: set.layout) ?? .grid
        if let main = set.mainIndex.flatMap({ opened[$0] }) { mainID = main }
        // Its sizes only make sense with every picture there.
        if missed == 0, tiles.count > 1, let saved = set.sizes, saved.count == tiles.count, saved.allSatisfy({ $0 > 0 }) {
            setSizes(saved.map { Double($0) / 100 })
            refit()
        }
        if let sound = set.soundIndex.flatMap({ opened[$0] }) { select(sound) }
        return missed
    }

    /// The outline moved: the sound follows now, the TV's mode once it rests.
    func select(_ id: UUID?) {
        guard selectedID != id else { return }
        selectedID = id
        applyAudio()
        scheduleMode()
    }

    func togglePlayPause() {
        selected?.engine.togglePlayPause()
    }

    // MARK: Lifecycle

    /// Full screen on one picture: every stream closes (the player opens
    /// its own); the pictures and the TV's mode stay for the way back.
    func suspend() {
        suspended = true
        modeTask?.cancel()
        tiles.forEach { close($0) }
    }

    /// Back from full screen: the pictures play again.
    func resume() {
        guard suspended else { return }
        suspended = false
        LiveTVGuidePreview.stopActive()
        tiles.forEach { start($0) }
        applyAudio()
        scheduleMode()
    }

    /// Leaving Multiview for good. `keepDisplayMode`: the full-screen player
    /// takes over and writes its own.
    func end(keepDisplayMode: Bool) {
        backgroundSuspended = false
        modeTask?.cancel()
        tiles.forEach {
            close($0)
            $0.watchers.removeAll()
        }
        tiles.removeAll()
        selectedID = nil
        mainID = nil
        resetSizes()
        if !keepDisplayMode { LiveTVDisplayCriteria.release() }
        if isLogging {
            isLogging = false
            LiveTVPlaybackLog.shared.endCapture("multiview")
        }
    }

    /// Counted in `LiveTVPlaybackLog` while Multiview has pictures.
    @ObservationIgnored private var isLogging = false

    // MARK: Streams

    private func start(_ tile: LiveTVMultiviewTile) {
        tile.loadTask?.cancel()
        tile.isPlaying = false
        // A fresh start: an earlier failure (a connection taken, an error)
        // no longer stands over a picture that now plays.
        tile.failure = nil
        let channel = tile.channel
        if !isLogging {
            isLogging = true
            LiveTVPlaybackLog.shared.beginCapture("multiview")
        }
        LiveTVPlaybackLog.shared.log("multiview", "tile \(tile.id.uuidString.prefix(4)) start #\(channel.number) "
                                     + "\(channel.name) (stream \(channel.streamID)), \(tiles.count) tiles")
        tile.loadTask = Task { [weak self, weak tile] in
            guard let self, let tile else { return }
            await self.refreshProgramme(tile)
            guard let url = LiveTVLiveStream.url(for: channel, settings: self.settings) else {
                tile.failure = LiveTVText.string("livetv.player.noAccount", "This channel's account is missing.")
                return
            }
            // The limit may not be read yet (the first picture starts before
            // the tray asks): read it now, so the budget uses the real one.
            var max = self.maxConnections[channel.accountID]
            if max == nil, let known = await LiveTVAccountFacts.status(for: channel.accountID)?.maxConnections {
                self.maxConnections[channel.accountID] = known
                max = known
            }
            guard !Task.isCancelled else { return }
            // An unknown limit lets pictures in (`refusal`), so the budget
            // mustn't read it as 1: each new tile on the account closed the
            // one before. Up to Multiview's own capacity then.
            let lease = await LiveTVConnectionBudget.shared.acquire(
                accountID: channel.accountID, streamID: channel.streamID, maxConnections: max ?? Self.capacity
            ) { [weak self, weak tile] lease in
                guard let tile else { return }
                await self?.evicted(tile, lease)
            }
            guard !Task.isCancelled, tile.channel == channel else {
                await LiveTVConnectionBudget.shared.release(lease)
                return
            }
            tile.lease = lease
            // Taken by a newer stream before it was stored here (its `close`
            // found nothing to stop): don't open over the account's limit.
            guard await LiveTVConnectionBudget.shared.isOpen(lease) else {
                self.evicted(tile, lease)
                return
            }
            guard !Task.isCancelled, tile.channel == channel else { return }
            tile.engine.volume = tile.id == self.selectedID ? 1 : 0
            // The guide sync waits until this picture is up. It is told, not
            // waited for: it can be in the middle of an import.
            let syncPaused = Task { await LiveTVSyncService.shared.streamStarting() }
            defer {
                Task {
                    await syncPaused.value
                    await LiveTVSyncService.shared.streamStartFinished()
                }
            }
            do {
                try await tile.engine.load(url: url, options: Self.options(userAgent: self.settings.userAgent))
                let deadline = Date().addingTimeInterval(10)
                while !Task.isCancelled, !tile.isPlaying, tile.failure == nil, Date() < deadline {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            } catch is CancellationError {
            } catch {
                Self.logger.info("Multiview picture failed: \(String(describing: error), privacy: .public)")
                LiveTVPlaybackLog.shared.log("multiview", "tile \(tile.id.uuidString.prefix(4)) load threw: "
                                             + "\(String(describing: error)) errorInfo=\(String(describing: tile.engine.errorInfo))")
                tile.failure = LiveTVText.string("livetv.player.failed", "This channel can't be played right now.")
            }
        }
    }

    /// Another stream on the account needed this tile's connection: its
    /// picture stops and says why, rather than stay open past the limit.
    private func evicted(_ tile: LiveTVMultiviewTile, _ lease: LiveTVConnectionBudget.Lease) {
        guard tile.lease == lease else { return }
        tile.lease = nil
        close(tile)
        tile.failure = LiveTVText.string("livetv.multiview.connectionTaken",
                                         "Another channel needed this account's connection.")
    }

    private func close(_ tile: LiveTVMultiviewTile) {
        LiveTVPlaybackLog.shared.log("multiview", "tile \(tile.id.uuidString.prefix(4)) closed")
        tile.loadTask?.cancel()
        tile.loadTask = nil
        tile.engine.stop(resetDisplayCriteria: false)
        tile.isPlaying = false
        if let lease = tile.lease {
            tile.lease = nil
            Task { await LiveTVConnectionBudget.shared.release(lease, streamed: true) }
        }
    }

    /// Live, and never a display switch of the engine's own: the model
    /// writes the TV's mode for the selected picture. Match Content reads
    /// off and no HDR master is tried (a refusal would be remembered for the
    /// full-screen player too); an HDR source plays as HDR once the TV is in
    /// HDR, and tone-mapped until then.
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

    private func watch(_ tile: LiveTVMultiviewTile) {
        let engine = tile.engine
        engine.$playbackPhase
            .receive(on: DispatchQueue.main)
            .sink { [weak tile] phase in
                guard let tile else { return }
                LiveTVPlaybackLog.shared.log("multiview", "tile \(tile.id.uuidString.prefix(4)) engine phase \(String(describing: phase))")
                switch phase {
                case .playing: tile.isPlaying = true
                case .error(let message):
                    tile.isPlaying = false
                    tile.failure = message
                default: break
                }
            }
            .store(in: &tile.watchers)
        engine.$sourceVideoFrameRate.combineLatest(engine.$sourceVideoFormat, engine.$sourceVideoHeight)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak tile] rate, format, height in
                guard let self, let tile else { return }
                let changed = tile.frameRate != rate || tile.sourceFormat != format
                tile.frameRate = rate
                tile.sourceFormat = format
                tile.sourceHeight = height
                // The selected picture's mode is known only now.
                if changed, tile.id == self.selectedID { self.scheduleMode() }
            }
            .store(in: &tile.watchers)
    }

    /// The labels are about to show: programmes that have ended since they
    /// were read are read again (local cache only).
    func refreshEndedProgrammes(now: Date = Date()) {
        for tile in tiles where tile.programme.map({ $0.stop <= now }) == true {
            Task { await refreshProgramme(tile) }
        }
    }

    private func refreshProgramme(_ tile: LiveTVMultiviewTile) async {
        let channel = tile.channel
        let now = Date()
        let list = (try? await LiveTVStore.shared.programmes(
            accountID: channel.accountID, channelKeys: [channel.guideKey],
            from: now.addingTimeInterval(-6 * 3600), to: now.addingTimeInterval(3600)
        ))?[channel.guideKey] ?? []
        guard tile.channel == channel else { return }
        tile.programme = list.first { $0.start <= now && now < $0.stop }
    }

    // MARK: Sound and the TV's mode

    private func applyAudio() {
        for tile in tiles { tile.engine.volume = tile.id == selectedID ? 1 : 0 }
    }

    /// After `modeDelay` on the same picture, the TV takes its rate and
    /// dynamic range (Match frame rate on, Match Content on in tvOS).
    private func scheduleMode() {
        modeTask?.cancel()
        guard !suspended, settings.frameRateMatching == .auto, let id = selectedID else { return }
        modeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.modeDelay)
            guard let self, !Task.isCancelled, self.selectedID == id, let tile = self.selected,
                  let rate = tile.frameRate
            else { return }
            LiveTVDisplayCriteria.match(rate: rate, range: Self.range(for: tile.sourceFormat))
        }
    }

    /// HDR only where Silo's HDR setting allows it and the TV can show it;
    /// Dolby Vision asks for its HDR10 base (the route these pictures take).
    static func range(for format: VideoFormat, hdrAllowed: Bool = PlayerSettings.shared.hdrEnabled
                        && AVPlayer.eligibleForHDRPlayback) -> LiveTVDisplayCriteria.Range {
        guard hdrAllowed else { return .sdr }
        switch format {
        case .sdr: return .sdr
        case .hlg: return .hlg
        case .hdr10, .hdr10Plus, .dolbyVision: return .pq
        @unknown default: return .sdr
        }
    }
}
#endif
