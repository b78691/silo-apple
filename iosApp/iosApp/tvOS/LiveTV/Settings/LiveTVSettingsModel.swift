#if os(tvOS)
import Foundation
import Observation

/// State behind Live TV Settings. Reads the local cache only; Refresh Now is
/// the one action that reaches the provider (rate-limited by the sync service).
///
/// The account list comes straight from `LiveTVAccountStore`, so every
/// button works the moment the screen opens; the cached figures (channels,
/// groups, last sync) fill in a moment later.
@MainActor
@Observable
final class LiveTVSettingsModel {
    enum Section: String, CaseIterable, Identifiable {
        case accounts, guide, channels, playback, parental
        var id: String { rawValue }
    }

    struct AccountSummary: Identifiable, Equatable {
        var account: LiveTVAccount
        var status: LiveTVAccountStatus
        var channelCount: Int
        var groupCount: Int
        var requestsLast24h: Int
        var id: String { account.id }
    }

    var section: Section = .accounts
    /// The account the guide shows; the per-account rows (groups, order,
    /// locks, Refresh Guide Now) act on it.
    var activeAccountID: String?

    var activeSummary: AccountSummary? {
        summaries.first { $0.id == activeAccountID } ?? summaries.first
    }
    private(set) var summaries: [AccountSummary] = []
    /// The outcome of the last Refresh Now, per account, shown for a while.
    private(set) var refreshMessages: [String: String] = [:]
    /// Accounts whose Refresh Now is waiting for an answer.
    private(set) var refreshing: Set<String> = []
    /// Bumped when a setting changes so rows re-read `LiveTVSettings`.
    private(set) var revision = 0

    let settings: LiveTVSettings
    private let accounts: LiveTVAccountStore
    private let store: LiveTVStore
    private let demo: Bool
    @ObservationIgnored private var messageClears: [String: Task<Void, Never>] = [:]

    init(settings: LiveTVSettings = .shared, accounts: LiveTVAccountStore = .shared, store: LiveTVStore = .shared,
         demo: Bool = false) {
        self.settings = settings
        self.accounts = accounts
        self.store = store
        self.demo = demo
    }

    /// The accounts, at once (no cache read); keeps figures already loaded.
    func loadAccounts() {
        if demo {
            summaries = [Self.demoSummary]
            return
        }
        let previous = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        summaries = accounts.accounts.map { account in
            var summary = previous[account.id] ?? AccountSummary(
                account: account, status: LiveTVAccountStatus(accountID: account.id),
                channelCount: 0, groupCount: 0, requestsLast24h: 0
            )
            summary.account = account
            return summary
        }
    }

    /// The accounts, then each one's cached figures.
    func load() async {
        loadAccounts()
        guard !demo else { return }
        let since = Date().addingTimeInterval(-86_400)
        for account in summaries.map(\.account) {
            let status = (try? await store.status(for: account.id)) ?? LiveTVAccountStatus(accountID: account.id)
            let channels = (try? await store.channelCount(accountID: account.id)) ?? 0
            let groups = (try? await store.categories(accountID: account.id).count) ?? 0
            let requests = await LiveTVRequestLog.shared.count(since: since, accountID: account.id)
            guard let index = summaries.firstIndex(where: { $0.id == account.id }) else { continue }
            summaries[index].status = status
            summaries[index].channelCount = channels
            summaries[index].groupCount = groups
            summaries[index].requestsLast24h = requests
        }
    }

    func isRefreshing(_ accountID: String) -> Bool { refreshing.contains(accountID) }

    func refreshMessage(_ accountID: String?) -> String? {
        accountID.flatMap { refreshMessages[$0] }
    }

    /// Refresh Now. A press while a sync runs joins it; the button shows the
    /// sync's progress meanwhile (`LiveTVSyncMonitor`).
    func refreshNow(_ accountID: String) async {
        guard !demo, !refreshing.contains(accountID) else { return }
        refreshing.insert(accountID)
        setMessage(nil, for: accountID)
        let outcome = await LiveTVSyncService.shared.refreshNow(accountID: accountID)
        refreshing.remove(accountID)
        switch outcome {
        case .synced, .upToDate:
            setMessage(LiveTVText.string("livetv.settings.justNow", "Updated just now"), for: accountID)
        case .throttled:
            setMessage(LiveTVText.string("livetv.settings.throttled", "Refreshed a moment ago"), for: accountID)
        case .failed(let error):
            setMessage(LiveTVErrorText.message(for: error), for: accountID)
        case .missingAccount:
            setMessage(LiveTVText.string("livetv.settings.noPassword", "The saved password is missing. Edit the account."),
                       for: accountID)
        case .backingOff, .cancelled:
            break
        }
        await load()
    }

    /// Shows `message` on the account's Refresh button for a few seconds.
    private func setMessage(_ message: String?, for accountID: String) {
        messageClears[accountID]?.cancel()
        refreshMessages[accountID] = message
        guard message != nil else { return }
        messageClears[accountID] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshMessages[accountID] = nil
        }
    }

    /// Saves the account's own guide address (empty goes back to the
    /// provider's) and fetches the guide from it now: the old guide's
    /// validators are dropped so the next sync downloads in full.
    func setCustomGuide(_ text: String, accountID: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var url: URL?
        if !trimmed.isEmpty {
            let full = trimmed.contains("://") ? trimmed : "http://" + trimmed
            guard let parsed = URL(string: full), let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", parsed.host?.isEmpty == false
            else {
                setMessage(LiveTVText.string("livetv.customGuide.invalid", "That isn't a web address."), for: accountID)
                return
            }
            url = parsed
        }
        guard url != accounts.customGuideURL(accountID) else { return }
        accounts.setCustomGuideURL(url, accountID: accountID)
        try? await store.updateStatus(accountID) { s in
            s.epgETag = nil
            s.epgLastModified = nil
            s.lastEPGSync = nil
        }
        changed()
        Task { await LiveTVSyncService.shared.syncIfNeeded(accountID: accountID) }
    }

    func remove(_ accountID: String) async {
        await LiveTVSyncService.shared.cancel(accountID: accountID)
        accounts.remove(accountID)
        LiveTVReminders.shared.removeAccount(accountID)
        loadAccounts()
        try? await store.removeAccount(accountID)
        await LiveTVClientRegistry.shared.remove(accountID: accountID)
    }

    func changed() {
        cachedPinIsSet = nil
        revision += 1
    }

    // MARK: Backup

    /// "Restored 14:05" (this launch filled the app from the copy), else
    /// "Saved 9 Dec 14:05", or "Not saved yet".
    var backupStatus: String {
        _ = revision
        if demo { return LiveTVText.string("livetv.backup.saved", "Saved \(Self.backupTime(Date()))") }
        let backup = LiveTVBackup.shared
        if let restored = backup.restoredAt {
            return LiveTVText.string("livetv.backup.restored", "Restored \(Self.backupTime(restored))")
        }
        guard let saved = backup.savedAt else {
            return LiveTVText.string("livetv.backup.none", "Not saved yet")
        }
        return LiveTVText.string("livetv.backup.saved", "Saved \(Self.backupTime(saved))")
    }

    /// Writes the copy now (it is also written a moment after every change).
    func backUpNow() {
        guard !demo else { return }
        LiveTVBackup.shared.saveNow()
        changed()
    }

    /// The time today, else the day and the time (24-hour).
    static func backupTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = LiveTVGuideFormat.clock(date, calendar: calendar)
        guard !calendar.isDate(date, inSameDayAs: now) else { return time }
        let day = date.formatted(.dateTime.day().month(.abbreviated))
        return "\(day) \(time)"
    }

    // MARK: Counts (demo mode returns the design's numbers)

    var isDemo: Bool { demo }

    func hiddenCount(_ accountID: String) -> Int { demo ? 14 : accounts.hiddenCategories(accountID).count }
    func favouriteCount(_ accountID: String) -> Int { demo ? 12 : accounts.favourites(accountID).count }
    func lockedCount(_ accountID: String) -> Int { demo ? 4 : accounts.lockedCategories(accountID).count }
    /// A Keychain read, so remembered until a setting changes (`changed()`).
    var pinIsSet: Bool {
        if demo { return true }
        if let cachedPinIsSet { return cachedPinIsSet }
        let isSet = LiveTVKeychain.shared.parentalPIN != nil
        cachedPinIsSet = isSet
        return isSet
    }

    @ObservationIgnored private var cachedPinIsSet: Bool?

    // MARK: Section subtitles

    func subtitle(for section: Section) -> String {
        _ = revision
        switch section {
        case .accounts:
            let n = summaries.count
            let active = activeSummary?.status.status ?? (demo ? "Active" : nil)
            let providers = n == 1 ? LiveTVText.string("livetv.settings.oneProvider", "1 provider")
                : LiveTVText.string("livetv.settings.providers", "\(n) providers")
            return [providers, active].compactMap { $0 }.joined(separator: " · ")
        case .guide:
            let updated = activeSummary?.status.lastEPGSync.map { LiveTVGuideFormat.clock($0) } ?? (demo ? "07:02" : nil)
            return LiveTVText.string("livetv.settings.guideSub", "Provider EPG") + (updated.map { " · " + LiveTVText.string("livetv.settings.updated", "updated \($0)") } ?? "")
        case .channels:
            let total = activeSummary?.groupCount ?? 0
            let hidden = activeSummary.map { hiddenCount($0.id) } ?? 0
            return LiveTVText.string("livetv.settings.groupsShown", "\(max(total - hidden, 0)) of \(total) groups shown")
        case .playback:
            let format = settings.streamFormat == .hls ? "HLS" : "MPEG-TS"
            let reconnect = settings.autoReconnect ? LiveTVText.string("livetv.settings.reconnectOn", "auto-reconnect on")
                : LiveTVText.string("livetv.settings.reconnectOff", "auto-reconnect off")
            return "\(format) · \(reconnect)"
        case .parental:
            return settings.lockAdultGroups ? LiveTVText.string("livetv.settings.adultLocked", "Adult groups locked")
                : LiveTVText.string("livetv.settings.noLocks", "No groups locked")
        }
    }

    static let demoSummary: AccountSummary = {
        var status = LiveTVAccountStatus(accountID: "demo")
        status.status = "Active"
        var c = DateComponents(); c.year = 2027; c.month = 3; c.day = 14
        status.expiresAt = Calendar.current.date(from: c)
        status.maxConnections = 2
        status.activeConnections = 1
        status.lastChannelSync = LiveTVDemoSource.base.addingTimeInterval(2 * 60)
        status.lastEPGSync = status.lastChannelSync
        return AccountSummary(
            account: LiveTVAccount(id: "demo", name: "Home Provider", server: "http://line.provider.tv:8080",
                                   username: "silo_user", createdAt: Date()),
            status: status, channelCount: 412, groupCount: 52, requestsLast24h: 4
        )
    }()
}
#endif
