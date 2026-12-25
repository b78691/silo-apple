#if os(tvOS)
import Foundation
import os

enum LiveTVSyncOutcome: Equatable, Sendable {
    /// Everything was fresh: no request was made.
    case upToDate
    case synced(channels: Bool, guide: Bool)
    /// Refresh Now was pressed again within its cooldown.
    case throttled(until: Date)
    /// Recent failures: nothing is requested until `until`.
    case backingOff(until: Date)
    case failed(XtreamError)
    case missingAccount
    case cancelled
}

/// Owns one `XtreamClient` per account so every caller shares its serial
/// request queue.
actor LiveTVClientRegistry {
    static let shared = LiveTVClientRegistry()

    private var clients: [String: (credentials: XtreamCredentials, client: XtreamClient)] = [:]
    private let transport: LiveTVTransport
    private let retry: LiveTVRetryPolicy
    private let log: LiveTVRequestLog
    private let sleep: @Sendable (TimeInterval) async throws -> Void

    init(
        transport: LiveTVTransport = LiveTVURLSessionTransport.shared,
        retry: LiveTVRetryPolicy = LiveTVRetryPolicy(),
        log: LiveTVRequestLog = .shared,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
        }
    ) {
        self.transport = transport
        self.retry = retry
        self.log = log
        self.sleep = sleep
    }

    func client(accountID: String, credentials: XtreamCredentials) -> XtreamClient {
        if let existing = clients[accountID], existing.credentials == credentials { return existing.client }
        let client = XtreamClient(
            accountID: accountID, credentials: credentials, transport: transport, retry: retry, log: log,
            sleep: sleep
        )
        clients[accountID] = (credentials, client)
        return client
    }

    func remove(accountID: String) {
        clients[accountID] = nil
    }
}

/// Keeps every account's cached lineup and guide fresh, within the request
/// budget: a cold sync is at most four requests (account, categories, all
/// channels, XMLTV); a launch inside the refresh interval is none.
///
/// One sync per account at a time (duplicate triggers join the running one),
/// at utility priority, never while a stream is starting.
actor LiveTVSyncService {
    static let shared = LiveTVSyncService()

    private let store: LiveTVStore
    private let accounts: LiveTVAccountStore
    private let settings: LiveTVSettings
    private let clients: LiveTVClientRegistry
    private let now: @Sendable () -> Date
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Sync")

    private var running: [String: Task<LiveTVSyncOutcome, Never>] = [:]
    private var startingStreams = 0
    private var startWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        store: LiveTVStore = LiveTVStore.shared,
        accounts: LiveTVAccountStore = .shared,
        settings: LiveTVSettings = .shared,
        clients: LiveTVClientRegistry = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.accounts = accounts
        self.settings = settings
        self.clients = clients
        self.now = now
    }

    // MARK: Triggers

    /// Launch, tab open, account added: syncs only what is stale.
    @discardableResult
    func syncIfNeeded(accountID: String) async -> LiveTVSyncOutcome {
        await join(accountID: accountID, manual: false)
    }

    /// Refresh Now: refreshes everything, at most once per 5 minutes.
    @discardableResult
    func refreshNow(accountID: String) async -> LiveTVSyncOutcome {
        let policy = LiveTVRefreshPolicy(settings: settings)
        if let status = try? await store.status(for: accountID),
           let until = policy.manualRefreshAvailable(status, now: now()) {
            return .throttled(until: until)
        }
        return await join(accountID: accountID, manual: true)
    }

    func cancel(accountID: String) {
        running[accountID]?.cancel()
    }

    /// The user saved new login details: a failure from the old ones says
    /// nothing about these, so the next sync runs at once.
    func credentialsChanged(accountID: String) async {
        try? await store.updateStatus(accountID) { s in
            s.lastError = nil
            s.lastErrorAt = nil
            s.backoffUntil = nil
        }
    }

    // MARK: Playback gate

    /// The player calls this before opening a stream; syncs pause their next
    /// request until `streamStartFinished()`.
    func streamStarting() {
        startingStreams += 1
    }

    func streamStartFinished() {
        startingStreams = max(startingStreams - 1, 0)
        if startingStreams == 0 {
            let waiters = startWaiters
            startWaiters.removeAll()
            waiters.forEach { $0.resume() }
        }
    }

    private func waitForQuietPlayback() async {
        guard startingStreams > 0 else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    // MARK: Sync

    private func join(accountID: String, manual: Bool) async -> LiveTVSyncOutcome {
        if let task = running[accountID] {
            return await task.value
        }
        let task = Task(priority: .utility) { [weak self] () -> LiveTVSyncOutcome in
            guard let self else { return .cancelled }
            await self.acquireSyncSlot(accountID: accountID)
            var outcome = LiveTVSyncOutcome.cancelled
            if !Task.isCancelled {
                outcome = await self.perform(accountID: accountID, manual: manual)
            } else {
                LiveTVSyncMonitor.post(.activity(nil), accountID: accountID)
            }
            await self.releaseSyncSlot()
            return outcome
        }
        running[accountID] = task
        let outcome = await task.value
        running[accountID] = nil
        return outcome
    }

    // MARK: One sync at a time

    // Accounts sync one after another, never side by side: two large
    // channel lists and guides at once would double the memory, the disk
    // writes and the CPU, which is what makes adding a second provider while
    // the first is still syncing lag. A second account waits its turn.
    private var syncSlotBusy = false
    private var slotWaiters: [CheckedContinuation<Void, Never>] = []

    private func acquireSyncSlot(accountID: String) async {
        guard syncSlotBusy else {
            syncSlotBusy = true
            return
        }
        LiveTVSyncMonitor.post(.activity(.queued), accountID: accountID)
        // `releaseSyncSlot` hands the slot straight over: it stays busy.
        await withCheckedContinuation { slotWaiters.append($0) }
    }

    private func releaseSyncSlot() {
        if slotWaiters.isEmpty {
            syncSlotBusy = false
        } else {
            slotWaiters.removeFirst().resume()
        }
    }

    private func perform(accountID: String, manual: Bool) async -> LiveTVSyncOutcome {
        guard let account = accounts.accounts.first(where: { $0.id == accountID }),
              let credentials = accounts.credentials(for: account)
        else { return .missingAccount }

        let policy = LiveTVRefreshPolicy(settings: settings)
        let started = now()
        var status: LiveTVAccountStatus
        do { status = try await store.status(for: accountID) } catch { status = LiveTVAccountStatus(accountID: accountID) }

        if !manual, let until = policy.isBackingOff(status, now: started) {
            return .backingOff(until: until)
        }
        let channelCount = (try? await store.channelCount(accountID: accountID)) ?? 0
        let hasGuide = (try? await store.hasGuide(accountID: accountID)) ?? false
        let needChannels = manual || policy.needsChannelSync(status, hasChannels: channelCount > 0, now: started)
        let needGuide = manual || policy.needsGuideSync(status, hasGuide: hasGuide, now: started)
        guard needChannels || needGuide else { return .upToDate }

        if manual {
            try? await store.updateStatus(accountID) { $0.lastManualRefresh = started }
        }
        let client = await clients.client(accountID: accountID, credentials: credentials)
        defer { LiveTVSyncMonitor.post(.activity(nil), accountID: accountID) }

        do {
            if needChannels {
                LiveTVSyncMonitor.post(.activity(.channels), accountID: accountID)
                await waitForQuietPlayback()
                let info = try await client.accountInfo()
                await waitForQuietPlayback()
                let categories = try await client.liveCategories()
                await waitForQuietPlayback()
                let streams = try await client.liveStreams()
                // An empty answer never replaces a lineup we have: a panel
                // glitch is far likelier than a provider with no channels.
                if streams.isEmpty, channelCount > 0 { throw XtreamError.invalidResponse }
                try await store.replaceLineup(accountID: accountID, categories: categories, streams: streams)
                // The guide shows the channels now, without waiting for the
                // TV guide download below.
                LiveTVSyncMonitor.post(.lineup, accountID: accountID)
                let syncedAt = now()
                try await store.updateStatus(accountID) { s in
                    s.status = info.userInfo.status
                    s.expiresAt = info.userInfo.expiresAt
                    s.isTrial = info.userInfo.isTrial
                    s.maxConnections = info.userInfo.maxConnections
                    s.activeConnections = info.userInfo.activeConnections
                    s.serverTimeZone = info.serverInfo.timeZoneIdentifier
                    s.serverClockOffset = info.serverInfo.timestampNow.map { $0.timeIntervalSince(syncedAt) } ?? 0
                    s.lastAccountSync = syncedAt
                    s.lastChannelSync = syncedAt
                    s.lastError = nil
                    s.lastErrorAt = nil
                    s.backoffUntil = nil
                }
            }
            if needGuide {
                try await syncGuide(accountID: accountID, client: client, manual: manual)
            }
            return .synced(channels: needChannels, guide: needGuide)
        } catch {
            let failure = Self.xtreamError(error)
            if failure == .cancelled || Task.isCancelled { return .cancelled }
            Self.logger.error("Live TV sync failed: \(String(describing: failure), privacy: .public)")
            let failedAt = now()
            let hasChannels = ((try? await store.channelCount(accountID: accountID)) ?? 0) > 0
            try? await store.updateStatus(accountID) { s in
                s.lastError = Self.describe(failure)
                s.lastErrorAt = failedAt
                s.backoffUntil = policy.backoffAfterFailure(now: failedAt, hasChannels: hasChannels)
            }
            return .failed(failure)
        }
    }

    private func syncGuide(accountID: String, client: XtreamClient, manual: Bool) async throws {
        let status = try await store.status(for: accountID)
        let hasGuide = (try? await store.hasGuide(accountID: accountID)) ?? false
        LiveTVSyncMonitor.post(.activity(.guideDownload(received: 0, expected: nil)), accountID: accountID)
        await waitForQuietPlayback()
        // Validators only help when the cached guide is still there to keep.
        // Refresh Now sends them too: an unchanged guide costs a 304, not
        // another full download.
        // A guide address of the user's own replaces the provider's XMLTV.
        let external = accounts.customGuideURL(accountID)
        let downloadProgress = LiveTVDownloadProgress(accountID: accountID)
        let download = try await client.downloadXMLTV(
            etag: hasGuide ? status.epgETag : nil,
            lastModified: hasGuide ? status.epgLastModified : nil,
            from: external,
            progress: { downloadProgress.read($0, of: $1) }
        )
        let syncedAt = now()
        switch download {
        case .notModified:
            try await store.updateStatus(accountID) { $0.lastEPGSync = syncedAt }
        case .downloaded(let file, let etag, let lastModified, let bytes):
            defer { try? FileManager.default.removeItem(at: file) }
            let window = DateInterval(
                start: syncedAt.addingTimeInterval(-TimeInterval(settings.epgPastDays) * 86_400),
                end: syncedAt.addingTimeInterval(TimeInterval(settings.epgFutureDays) * 86_400)
            )
            let keys = try await store.guideKeys(accountID: accountID)
            let unnamed = try await namesWithoutGuideID(accountID: accountID, allChannels: external != nil)
            var importer = XMLTVImporter(
                store: store, accountID: accountID,
                wantedKeys: Set(keys.filter { !$0.hasPrefix("stream:") }),
                namesWithoutGuideID: unnamed,
                window: window,
                timeOffset: TimeInterval(settings.epgTimeOffsetMinutes) * 60
            )
            let reporter = LiveTVImportProgress(accountID: accountID, totalBytes: bytes)
            importer.progress = { reporter.read($0) }
            LiveTVSyncMonitor.post(.activity(.guideImport(0)), accountID: accountID)
            let result = try await importer.run(file: file)
            try await store.pruneProgrammes(accountID: accountID, before: window.start)
            await store.checkpoint()
            let imported = result.programmesWritten > 0
            try await store.updateStatus(accountID) { s in
                s.lastEPGSync = syncedAt
                // An import that kept the old guide keeps its validators too,
                // so the next sync downloads again rather than getting a 304.
                if imported {
                    s.epgETag = etag
                    s.epgLastModified = lastModified
                    s.epgCoversUntil = result.coverageEnd
                }
                s.lastError = nil
                s.lastErrorAt = nil
                s.backoffUntil = nil
            }
            if imported { LiveTVSyncMonitor.post(.guide, accountID: accountID) }
        }
    }

    /// Normalised names of channels the provider gave no XMLTV id.
    /// With `allChannels` (a guide of the user's own, whose ids rarely match
    /// the provider's), every channel is matched by name as well.
    private func namesWithoutGuideID(accountID: String, allChannels: Bool = false) async throws -> [String: [String]] {
        var map: [String: [String]] = [:]
        for channel in try await store.allChannels(accountID: accountID) where allChannels || channel.guideKey.hasPrefix("stream:") {
            map[XMLTVImporter.normalisedName(channel.name), default: []].append(channel.guideKey)
        }
        return map
    }

    static func xtreamError(_ error: Error) -> XtreamError {
        if let x = error as? XtreamError { return x }
        if error is CancellationError { return .cancelled }
        if let url = error as? URLError { return url.code == .cancelled ? .cancelled : .transport(code: url.code.rawValue) }
        if error is LiveTVSQLiteError || error is GzipDecoder.Failure { return .invalidResponse }
        return .invalidResponse
    }

    /// English diagnostics for logs; the UI maps `XtreamError` to localized text.
    static func describe(_ error: XtreamError) -> String {
        switch error {
        case .notAuthorized(let status): return "not-authorized" + (status.map { ":\($0)" } ?? "")
        case .http(let status): return "http:\(status)"
        case .transport(let code): return "transport:\(code)"
        case .invalidResponse: return "invalid-response"
        case .cancelled: return "cancelled"
        }
    }
}

/// Turns the importer's byte count into whole-percent progress posts.
final class LiveTVImportProgress: @unchecked Sendable {
    private let accountID: String
    private let totalBytes: Int64
    private let lock = NSLock()
    private var lastPercent = -1

    init(accountID: String, totalBytes: Int64) {
        self.accountID = accountID
        self.totalBytes = totalBytes
    }

    func read(_ bytes: Int64) {
        guard totalBytes > 0 else { return }
        let fraction = min(Double(bytes) / Double(totalBytes), 1)
        let percent = Int(fraction * 100)
        lock.lock()
        let changed = percent != lastPercent
        if changed { lastPercent = percent }
        lock.unlock()
        if changed { LiveTVSyncMonitor.post(.activity(.guideImport(fraction)), accountID: accountID) }
    }
}

/// Posts the TV guide download's progress, only when the figure shown
/// changes (a whole percent, or a whole MB when the server gave no size).
final class LiveTVDownloadProgress: @unchecked Sendable {
    private let accountID: String
    private let lock = NSLock()
    private var lastFigure: Int64?

    init(accountID: String) {
        self.accountID = accountID
    }

    func read(_ received: Int64, of expected: Int64?) {
        // What `LiveTVSyncActivity.text` shows: the percent, or (as a
        // negative number) the whole MB.
        let figure: Int64
        if let expected, expected > 0, received <= expected {
            figure = received * 100 / expected
        } else {
            figure = -(received / 1_048_576) - 1
        }
        lock.lock()
        let changed = figure != lastFigure
        if changed { lastFigure = figure }
        lock.unlock()
        if changed {
            LiveTVSyncMonitor.post(.activity(.guideDownload(received: received, expected: expected)), accountID: accountID)
        }
    }
}

extension LiveTVStore {
    static let shared = LiveTVStore()
}
#endif
