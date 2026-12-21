#if os(tvOS)
import AetherEngine
import Foundation

/// A live channel already open and playing, muted, that the full-screen
/// player can take over as it is: the guide's preview of the channel that
/// was just chosen. Taking it over skips everything a start waits for
/// (connecting, working out what the stream is, the first segments), so the
/// picture is there on the press.
@MainActor
final class LiveTVOpenStream {
    let channel: LiveTVChannel
    let engine: AetherEngine
    /// Its connection; nil once it was closed or taken by another stream.
    private(set) var lease: LiveTVConnectionBudget.Lease?

    init(channel: LiveTVChannel, engine: AetherEngine, lease: LiveTVConnectionBudget.Lease) {
        self.channel = channel
        self.engine = engine
        self.lease = lease
    }

    /// Stops the stream and hands its connection back. Safe to call twice.
    func close() {
        engine.stop(resetDisplayCriteria: false)
        guard let lease else { return }
        self.lease = nil
        Task { await LiveTVConnectionBudget.shared.release(lease, streamed: true) }
    }

    /// Another stream on the account needed this connection (the budget has
    /// already let go of the lease).
    func evicted(_ evictedLease: LiveTVConnectionBudget.Lease) {
        guard lease == evictedLease else { return }
        lease = nil
        engine.stop(resetDisplayCriteria: false)
    }

    /// Playing now, with nothing about it that needs a fresh start.
    func isReady(settings: LiveTVSettings = .shared) -> Bool {
        lease != nil && Self.canTakeOver(engine, settings: settings)
    }

    // MARK: Which streams can be taken over

    static func canTakeOver(_ engine: AetherEngine, settings: LiveTVSettings = .shared) -> Bool {
        engine.playbackPhase == .playing
            && canTakeOver(source: engine.sourceVideoFormat, rate: engine.sourceVideoFrameRate,
                           matchesRate: settings.frameRateMatching == .auto,
                           hdrAllowed: LivePlayerModel.hdrAllowed)
    }

    /// An HDR or Dolby Vision channel the TV would show as such has to be
    /// opened by the player itself: a muted stream plays without switching
    /// the TV, so it was opened tone-mapped. With frame-rate matching on, the
    /// rate has to be known too, for the player to ask the TV for it.
    nonisolated static func canTakeOver(source: VideoFormat, rate: Double?, matchesRate: Bool, hdrAllowed: Bool) -> Bool {
        guard LivePlayerModel.playerMatchesRate(source: source, hdrAllowed: hdrAllowed) else { return false }
        return !matchesRate || rate.flatMap(LiveTVDisplayCriteria.snapped) != nil
    }

    /// The full-screen player's own options, made quiet: the app owns the
    /// display criteria and writes none, Match Content reads off (HDR is
    /// tone-mapped), and no HDR master is tried (a refusal would be
    /// remembered for the full player too). Everything else (buffer, rewind
    /// window, sound) is the player's, so a stream taken over is no
    /// different from one it opened.
    nonisolated static func quiet(_ options: LoadOptions) -> LoadOptions {
        var options = options
        options.displayCriteriaOwner = .host
        options.matchContentEnabled = false
        options.panelIsInHDRMode = false
        options.attemptsHDRMasterOnUnprovenPanel = false
        return options
    }

    // MARK: On its way to the player

    /// The preview's stream between the press and the player appearing.
    private static var waiting: LiveTVOpenStream?
    /// A player that never came for it: the stream closes after this long.
    static let claimWithin: TimeInterval = 5

    static func handOver(_ stream: LiveTVOpenStream) {
        dropWaiting()
        waiting = stream
        Task {
            if let lease = stream.lease {
                let held = await LiveTVConnectionBudget.shared.keep(lease) { [weak stream] lease in
                    await stream?.evicted(lease)
                }
                if !held { stream.evicted(lease) }
            }
            try? await Task.sleep(nanoseconds: UInt64(claimWithin * 1_000_000_000))
            if waiting === stream { dropWaiting() }
        }
    }

    /// The waiting stream, if it is `channel`'s and still playing.
    static func claim(_ channel: LiveTVChannel) -> LiveTVOpenStream? {
        guard let stream = waiting else { return nil }
        guard stream.channel.accountID == channel.accountID, stream.channel.streamID == channel.streamID,
              stream.isReady() else {
            dropWaiting()
            return nil
        }
        waiting = nil
        return stream
    }

    static func dropWaiting() {
        waiting?.close()
        waiting = nil
    }
}

/// What each account's status says (its connection limit, its server's time
/// zone), kept in memory.
///
/// Opening a channel needs the limit, and reading it from the store waited
/// behind whatever the store was doing: seconds, during a guide import. The
/// last answer is given at once and read again behind it, so a change in the
/// limit is known from the next channel on.
@MainActor
enum LiveTVAccountFacts {
    private static var known: [String: LiveTVAccountStatus] = [:]

    static func status(for accountID: String) async -> LiveTVAccountStatus? {
        if let status = known[accountID] {
            Task { _ = await read(accountID) }
            return status
        }
        return await read(accountID)
    }

    /// The limit last read, if any.
    static func maxConnections(_ accountID: String) -> Int? { known[accountID]?.maxConnections }

    /// Read ahead of the first channel (Live TV opening).
    static func warmUp(_ accountID: String) {
        Task { _ = await read(accountID) }
    }

    private static func read(_ accountID: String) async -> LiveTVAccountStatus? {
        let status = try? await LiveTVStore.shared.status(for: accountID)
        // Without a limit it isn't worth keeping: the first sync brings one.
        if let status, status.maxConnections != nil { known[accountID] = status }
        return status
    }
}
#endif
