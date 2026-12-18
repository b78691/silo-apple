#if os(tvOS)
import Foundation

/// Fetches listings for one channel the XMLTV guide does not cover, using
/// `get_short_epg` (or `get_simple_data_table` for catch-up channels).
///
/// Only when the user rests on that channel for at least 500 ms; a newer
/// focus cancels the wait. Each answer is reused for the guide refresh
/// interval, so moving back and forth over a channel costs one request.
actor LiveTVGuideFallback {
    static let shared = LiveTVGuideFallback()

    private let store: LiveTVStore
    private let accounts: LiveTVAccountStore
    private let settings: LiveTVSettings
    private let clients: LiveTVClientRegistry
    private let debounce: TimeInterval
    private let now: @Sendable () -> Date
    private var pending: Task<Bool, Never>?

    init(
        store: LiveTVStore = .shared,
        accounts: LiveTVAccountStore = .shared,
        settings: LiveTVSettings = .shared,
        clients: LiveTVClientRegistry = .shared,
        debounce: TimeInterval = 0.5,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.accounts = accounts
        self.settings = settings
        self.clients = clients
        self.debounce = debounce
        self.now = now
    }

    /// Focus rested on `channel`. Returns true when new listings were stored.
    @discardableResult
    func channelFocused(_ channel: LiveTVChannel) async -> Bool {
        pending?.cancel()
        let task = Task<Bool, Never> { [debounce] in
            try? await Task.sleep(nanoseconds: UInt64(debounce * 1_000_000_000))
            guard !Task.isCancelled else { return false }
            return await self.fetchIfMissing(channel)
        }
        pending = task
        return await task.value
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func fetchIfMissing(_ channel: LiveTVChannel) async -> Bool {
        let at = now()
        let policy = LiveTVRefreshPolicy(settings: settings)
        do {
            if try await store.hasListings(
                accountID: channel.accountID, channelKey: channel.guideKey,
                from: at, to: at.addingTimeInterval(2 * 3600)
            ) { return false }
            if let last = try await store.lastFallbackFetch(accountID: channel.accountID, streamID: channel.streamID),
               at.timeIntervalSince(last) < policy.fallbackLifetime {
                return false
            }
            if let status = try? await store.status(for: channel.accountID),
               policy.isBackingOff(status, now: at) != nil {
                return false
            }
        } catch {
            return false
        }
        guard !Task.isCancelled,
              let account = accounts.accounts.first(where: { $0.id == channel.accountID }),
              let credentials = accounts.credentials(for: account)
        else { return false }
        let client = await clients.client(accountID: account.id, credentials: credentials)
        do {
            let answer = channel.hasArchive
                ? try await client.simpleDataTable(streamID: channel.streamID)
                : try await client.shortEPG(streamID: channel.streamID)
            let offset = TimeInterval(settings.epgTimeOffsetMinutes) * 60
            let listings = answer.listings.map {
                LiveTVProgramme(
                    channelKey: channel.guideKey,
                    start: $0.start.addingTimeInterval(offset),
                    stop: $0.stop.addingTimeInterval(offset),
                    title: $0.title,
                    description: $0.description,
                    source: .shortEPG
                )
            }
            try await store.replaceFallbackListings(
                listings, accountID: channel.accountID, streamID: channel.streamID,
                channelKey: channel.guideKey, fetchedAt: at
            )
            return !listings.isEmpty
        } catch {
            // Remember the attempt so a failing channel isn't asked again
            // until the interval passes.
            try? await store.replaceFallbackListings(
                [], accountID: channel.accountID, streamID: channel.streamID,
                channelKey: channel.guideKey, fetchedAt: at
            )
            return false
        }
    }
}

/// Live stream connections per account, against `user_info.max_connections`.
/// The player opens a stream only through a lease, and a zap closes the old
/// lease before the new one opens, so Silo never holds more connections
/// than the account allows.
actor LiveTVConnectionBudget {
    static let shared = LiveTVConnectionBudget()

    struct Lease: Hashable, Sendable {
        let id = UUID()
        let accountID: String
        let streamID: Int
    }

    typealias Closer = @Sendable (Lease) async -> Void

    private var open: [String: [Lease]] = [:]
    /// How each open lease's stream is closed when a newer one needs its slot.
    private var closers: [Lease: Closer] = [:]
    private(set) var opened = 0

    func activeCount(accountID: String) -> Int { open[accountID]?.count ?? 0 }

    /// Reserves a connection. `close` is how this lease's own stream is
    /// stopped if a later lease needs its slot: when the account is at its
    /// limit, the oldest lease's `close` runs (and is awaited) before the
    /// new one is granted. (Every caller used to pass a `close` that did
    /// nothing, so the old stream stayed open past the account's limit.)
    func acquire(
        accountID: String, streamID: Int, maxConnections: Int?, close: @escaping Closer
    ) async -> Lease {
        let limit = max(maxConnections ?? 1, 1)
        while (open[accountID]?.count ?? 0) >= limit, let oldest = open[accountID]?.first {
            open[accountID]?.removeFirst()
            let closer = closers.removeValue(forKey: oldest)
            await closer?(oldest)
        }
        let lease = Lease(accountID: accountID, streamID: streamID)
        open[accountID, default: []].append(lease)
        closers[lease] = close
        opened += 1
        return lease
    }

    func release(_ lease: Lease) {
        open[lease.accountID]?.removeAll { $0 == lease }
        closers[lease] = nil
    }

    /// Whether `lease` still holds its slot. A caller checks it once it has
    /// stored the lease: a newer stream can take the slot in the moment
    /// between `acquire` returning and the caller storing it, when the
    /// caller's `close` finds nothing stored to stop, and the stream would
    /// then open over the account's limit.
    func isOpen(_ lease: Lease) -> Bool {
        open[lease.accountID]?.contains(lease) == true
    }

    /// Prewarming the next channel uses a second connection: only when the
    /// account allows more than one and one is free.
    func canPrewarm(accountID: String, maxConnections: Int?) -> Bool {
        guard let max = maxConnections, max > 1 else { return false }
        return activeCount(accountID: accountID) < max
    }
}
#endif
