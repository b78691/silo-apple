#if os(tvOS)
import Foundation
import UIKit

/// Settings › Accounts › Update channel lists automatically: fetches each
/// account's channel list again every `channelRefreshHours` (24 by default).
///
/// Only while the Live TV tab is on screen and Silo is in front, so it never
/// makes a request while Live TV isn't being used (the network log flags
/// those). The tab opening and Silo coming back to the front check at once;
/// while the tab stays open, one wake-up is set for when the next account is
/// due. No polling: nothing runs between those moments. Each sync is
/// `syncIfNeeded`, so the request budget, backoff and "never while a stream
/// starts" rules all still hold, and a guide that is due comes along too.
@MainActor
final class LiveTVAutoUpdate {
    static let shared = LiveTVAutoUpdate()

    /// However a failure or backoff falls, the next check is at least this
    /// far off, so a sync that can't run never turns into a loop.
    static let minimumWait: TimeInterval = 15 * 60

    private let settings: LiveTVSettings
    private let store: LiveTVStore
    private let accounts: @MainActor () -> [String]
    private let sync: (String) async -> Void
    private let now: () -> Date
    private let isInBackground: @MainActor () -> Bool

    private var visible = false
    private var wakeUp: Task<Void, Never>?
    private var checking: Task<Void, Never>?
    private var foreground: NSObjectProtocol?
    /// When the pending wake-up fires (tests and the log).
    private(set) var nextCheck: Date?

    init(
        settings: LiveTVSettings = .shared,
        store: LiveTVStore = .shared,
        accounts: @escaping @MainActor () -> [String] = { LiveTVAccountStore.shared.accounts.map(\.id) },
        sync: @escaping (String) async -> Void = { _ = await LiveTVSyncService.shared.syncIfNeeded(accountID: $0) },
        now: @escaping () -> Date = { Date() },
        isInBackground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }
    ) {
        self.settings = settings
        self.store = store
        self.accounts = accounts
        self.sync = sync
        self.now = now
        self.isInBackground = isInBackground
    }

    /// The Live TV tab is on screen.
    func tabAppeared() {
        visible = true
        if foreground == nil {
            foreground = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkNow() }
            }
        }
        checkNow()
    }

    /// The tab is gone: nothing is fetched until it comes back.
    func tabDisappeared() {
        visible = false
        cancelWakeUp()
        checking?.cancel()
        checking = nil
    }

    /// The setting or its interval changed: work the schedule out again.
    func settingsChanged() {
        guard visible else { return }
        checkNow()
    }

    func checkNow() {
        guard visible else { return }
        cancelWakeUp()
        // A check still running would set its own wake-up when it ends: this
        // one replaces it (a sync it started carries on regardless).
        checking?.cancel()
        checking = nil
        // A wake-up that lands while Silo is in the background waits for the
        // return to the front (`didBecomeActive` checks then).
        guard !isInBackground() else { return }
        guard settings.autoUpdateChannels else { return }
        checking = Task { [weak self] in await self?.check() }
    }

    /// Syncs every account that is due, then sets one wake-up for the next.
    func check() async {
        guard visible, settings.autoUpdateChannels else { return }
        let policy = LiveTVRefreshPolicy(settings: settings)
        var next: Date?
        for accountID in accounts() {
            if Task.isCancelled { return }
            guard let status = try? await store.status(for: accountID) else { continue }
            let at = now()
            if let due = policy.nextChannelSync(status), due <= at,
               policy.isBackingOff(status, now: at) == nil {
                await sync(accountID)
            }
            if Task.isCancelled { return }
            // Read again: a sync just now moved it on (or failed and backs off).
            let after = (try? await store.status(for: accountID)) ?? status
            guard var due = policy.nextChannelSync(after) else { continue }
            if let backoff = policy.isBackingOff(after, now: now()) { due = max(due, backoff) }
            next = min(next ?? due, due)
        }
        guard !Task.isCancelled, visible, settings.autoUpdateChannels, let next else { return }
        schedule(max(next, now().addingTimeInterval(Self.minimumWait)))
    }

    private func schedule(_ date: Date) {
        cancelWakeUp()
        nextCheck = date
        let wait = max(date.timeIntervalSince(now()), 0)
        wakeUp = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.checkNow()
        }
    }

    private func cancelWakeUp() {
        wakeUp?.cancel()
        wakeUp = nil
        nextCheck = nil
    }
}
#endif
