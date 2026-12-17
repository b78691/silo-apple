#if os(tvOS)
import Foundation
import Observation

/// What a running sync is doing, for the guide's and Settings' status line.
enum LiveTVSyncActivity: Equatable, Sendable {
    /// Waiting for another account's sync to finish (accounts take turns).
    case queued
    /// Account, categories and the channel list.
    case channels
    /// Downloading the XMLTV file: bytes so far, and its size if the server
    /// gave one.
    case guideDownload(received: Int64, expected: Int64?)
    /// Reading the XMLTV file into the cache (0…1 of the file).
    case guideImport(Double)

    var text: String {
        switch self {
        case .queued:
            return LiveTVText.string("livetv.sync.queued", "Waiting for another account…")
        case .channels:
            return LiveTVText.string("livetv.sync.channels", "Updating channels…")
        case .guideDownload(let received, let expected):
            // A percentage when the size is known. A compressed guide can
            // count more bytes than the size given, so past it (or with no
            // size) it says how much has come in.
            if let expected, expected > 0, received <= expected {
                let percent = min(Int(Double(received) / Double(expected) * 100), 99)
                return LiveTVText.string("livetv.sync.guideDownloadPercent", "Downloading TV guide · \(percent)%")
            }
            if received >= 1_048_576 {
                let megabytes = received / 1_048_576
                return LiveTVText.string("livetv.sync.guideDownloadSize", "Downloading TV guide · \(megabytes) MB")
            }
            return LiveTVText.string("livetv.sync.guideDownload", "Downloading TV guide…")
        case .guideImport(let fraction):
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
            return LiveTVText.string("livetv.sync.guideImport", "Loading TV guide · \(percent)%")
        }
    }
}

/// Sync progress and change notices on the main actor, so the guide can
/// show channels as soon as they are stored (without waiting for the TV
/// guide) and redraw when listings land, and Settings can show what Refresh
/// Now is doing. Posted from `LiveTVSyncService` without waiting.
@MainActor
@Observable
final class LiveTVSyncMonitor {
    static let shared = LiveTVSyncMonitor()

    enum Change: Sendable {
        case activity(LiveTVSyncActivity?)
        /// Categories and channels were replaced.
        case lineup
        /// A new guide became visible.
        case guide
    }

    private(set) var activities: [String: LiveTVSyncActivity] = [:]
    private(set) var lineupRevisions: [String: Int] = [:]
    private(set) var guideRevisions: [String: Int] = [:]
    /// The sequence number of each account's last applied activity, so an
    /// update that arrives late never overwrites a newer one.
    @ObservationIgnored private var activitySequence: [String: UInt64] = [:]

    func activity(_ accountID: String?) -> LiveTVSyncActivity? {
        accountID.flatMap { activities[$0] }
    }

    func lineupRevision(_ accountID: String?) -> Int {
        accountID.flatMap { lineupRevisions[$0] } ?? 0
    }

    func guideRevision(_ accountID: String?) -> Int {
        accountID.flatMap { guideRevisions[$0] } ?? 0
    }

    /// Callable from any context; applied on the main actor in order.
    nonisolated static func post(_ change: Change, accountID: String) {
        let sequence = liveTVSyncSequence.next()
        Task { @MainActor in
            shared.apply(change, accountID: accountID, sequence: sequence)
        }
    }

    func apply(_ change: Change, accountID: String, sequence: UInt64) {
        switch change {
        case .activity(let activity):
            guard sequence > (activitySequence[accountID] ?? 0) else { return }
            activitySequence[accountID] = sequence
            if activities[accountID] != activity { activities[accountID] = activity }
        case .lineup:
            lineupRevisions[accountID, default: 0] += 1
        case .guide:
            guideRevisions[accountID, default: 0] += 1
        }
    }
}

/// A thread-safe increasing counter.
final class LiveTVSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    func next() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        value += 1
        return value
    }
}

private let liveTVSyncSequence = LiveTVSequence()
#endif
