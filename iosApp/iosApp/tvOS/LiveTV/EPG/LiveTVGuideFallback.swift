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
            // Focus moved on: nothing was learnt about this channel, so keep
            // what is stored and let the next rest on it ask again.
            if (error as? XtreamError) == .cancelled || Task.isCancelled { return false }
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
    /// When this Apple TV's streams on each account closed, newest last.
    private var closedAt: [String: [Date]] = [:]

    func activeCount(accountID: String) -> Int { open[accountID]?.count ?? 0 }

    // MARK: Streams the provider may still be counting

    /// How long a closed stream is taken to still count at the provider,
    /// unless it says otherwise. The connection itself closes at once; the
    /// provider's `active_cons` drops when its server notices.
    static let lingerWindow: TimeInterval = 60

    /// How many of an account's connections guide previews may tie up, open
    /// or closed and still counted: two at most, always leaving one for the
    /// player (an account with a single connection has only that one).
    nonisolated static func previewAllowance(maxConnections: Int?) -> Int {
        min(2, max((maxConnections ?? 1) - 1, 1))
    }

    func recentlyClosed(accountID: String, now: Date = Date()) -> Int {
        closedAt[accountID]?.removeAll { now.timeIntervalSince($0) >= Self.lingerWindow }
        return closedAt[accountID]?.count ?? 0
    }

    /// Whether another preview fits (see `previewAllowance`). Without this, a
    /// few seconds' rest on one channel after another opened streams faster
    /// than the provider let go of them, and browsing alone read 5 of 5.
    func previewFits(accountID: String, maxConnections: Int?, now: Date = Date()) -> Bool {
        let used = activeCount(accountID: accountID) + recentlyClosed(accountID: accountID, now: now)
        return used < Self.previewAllowance(maxConnections: maxConnections)
    }

    /// The provider says `active` connections are in use: closed streams
    /// beyond that have gone.
    func providerCounts(_ active: Int, accountID: String) {
        let lingering = max(active - activeCount(accountID: accountID), 0)
        if let closed = closedAt[accountID], closed.count > lingering {
            closedAt[accountID] = Array(closed.suffix(lingering))
        }
    }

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
            closedAt[accountID, default: []].append(Date())
        }
        let lease = Lease(accountID: accountID, streamID: streamID)
        open[accountID, default: []].append(lease)
        closers[lease] = close
        opened += 1
        return lease
    }

    /// Hands a slot back. `streamed`: a stream was opened on it, which the
    /// provider may go on counting for a while.
    func release(_ lease: Lease, streamed: Bool = false, now: Date = Date()) {
        let held = isOpen(lease)
        open[lease.accountID]?.removeAll { $0 == lease }
        closers[lease] = nil
        if held, streamed { closedAt[lease.accountID, default: []].append(now) }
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

    /// An open stream changes hands (the guide's preview becomes the
    /// player's): `close` is now how it is stopped. False when its slot has
    /// gone meanwhile.
    func keep(_ lease: Lease, close: @escaping Closer) -> Bool {
        guard isOpen(lease) else { return false }
        closers[lease] = close
        return true
    }
}
#endif
