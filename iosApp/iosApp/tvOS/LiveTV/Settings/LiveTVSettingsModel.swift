#if os(tvOS)
import Foundation
import Observation

/// State behind Live TV Settings. Reads the local cache only; Refresh Now is
/// the one action that reaches the provider (rate-limited by the sync service).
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
    private(set) var summaries: [AccountSummary] = []
    private(set) var refreshMessage: String?
    private(set) var isRefreshing = false
    /// Bumped when a setting changes so rows re-read `LiveTVSettings`.
    private(set) var revision = 0

    let settings: LiveTVSettings
    private let accounts: LiveTVAccountStore
    private let store: LiveTVStore
    private let demo: Bool

    init(settings: LiveTVSettings = .shared, accounts: LiveTVAccountStore = .shared, store: LiveTVStore = .shared,
         demo: Bool = false) {
        self.settings = settings
        self.accounts = accounts
        self.store = store
        self.demo = demo
    }

    func load() async {
        if demo {
            summaries = [Self.demoSummary]
            return
        }
        var result: [AccountSummary] = []
        let since = Date().addingTimeInterval(-86_400)
        for account in accounts.accounts {
            let status = (try? await store.status(for: account.id)) ?? LiveTVAccountStatus(accountID: account.id)
            let channels = (try? await store.channelCount(accountID: account.id)) ?? 0
            let groups = (try? await store.categories(accountID: account.id).count) ?? 0
            let requests = await LiveTVRequestLog.shared.count(since: since, accountID: account.id)
            result.append(AccountSummary(account: account, status: status, channelCount: channels,
                                         groupCount: groups, requestsLast24h: requests))
        }
        summaries = result
    }

    func refreshNow(_ accountID: String) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let outcome = await LiveTVSyncService.shared.refreshNow(accountID: accountID)
        switch outcome {
        case .throttled, .upToDate:
            refreshMessage = LiveTVText.string("livetv.settings.justNow", "Updated just now")
        case .synced:
            refreshMessage = LiveTVText.string("livetv.settings.justNow", "Updated just now")
        case .failed(let error):
            refreshMessage = LiveTVErrorText.message(for: error)
        case .backingOff, .missingAccount, .cancelled:
            refreshMessage = nil
        }
        await load()
    }

    func remove(_ accountID: String) async {
        await LiveTVSyncService.shared.cancel(accountID: accountID)
        accounts.remove(accountID)
        try? await store.removeAccount(accountID)
        await LiveTVClientRegistry.shared.remove(accountID: accountID)
        await load()
    }

    func changed() { revision += 1 }

    // MARK: Counts (demo mode returns the design's numbers)

    var isDemo: Bool { demo }

    func hiddenCount(_ accountID: String) -> Int { demo ? 14 : accounts.hiddenCategories(accountID).count }
    func favouriteCount(_ accountID: String) -> Int { demo ? 12 : accounts.favourites(accountID).count }
    func lockedCount(_ accountID: String) -> Int { demo ? 4 : accounts.lockedCategories(accountID).count }
    var pinIsSet: Bool { demo || LiveTVKeychain.shared.parentalPIN != nil }

    // MARK: Section subtitles

    func subtitle(for section: Section) -> String {
        _ = revision
        switch section {
        case .accounts:
            let n = summaries.count
            let active = summaries.first?.status.status ?? (demo ? "Active" : nil)
            let providers = n == 1 ? LiveTVText.string("livetv.settings.oneProvider", "1 provider")
                : LiveTVText.string("livetv.settings.providers", "\(n) providers")
            return [providers, active].compactMap { $0 }.joined(separator: " · ")
        case .guide:
            let updated = summaries.first?.status.lastEPGSync.map { LiveTVGuideFormat.clock($0) } ?? (demo ? "07:02" : nil)
            return LiveTVText.string("livetv.settings.guideSub", "Provider EPG") + (updated.map { " · " + LiveTVText.string("livetv.settings.updated", "updated \($0)") } ?? "")
        case .channels:
            let total = summaries.first?.groupCount ?? 0
            let hidden = summaries.first.map { hiddenCount($0.id) } ?? 0
            return LiveTVText.string("livetv.settings.groupsShown", "\(total - hidden) of \(total) groups shown")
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
