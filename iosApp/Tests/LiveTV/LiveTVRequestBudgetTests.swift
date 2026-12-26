#if os(tvOS)
import XCTest
@testable import Silo

/// The provider request budget (§1.4): cold start ≤ 4 requests, warm start 0,
/// browsing 0, polite retries and backoff.
final class LiveTVRequestBudgetTests: XCTestCase {
    private var world: LiveTVTestWorld!

    override func setUp() { world = LiveTVTestWorld() }
    override func tearDown() async throws { await world.tearDown() }

    private func printLog(_ title: String) async {
        print("[LiveTV] ---- \(title) ----")
        let records = await world.log.all()
        if records.isEmpty { print("[LiveTV] (no requests)") }
        for record in records { print(record.line) }
    }

    func testColdStartIsFourRequestsAndWarmStartIsNone() async throws {
        let account = try world.addAccount()
        world.serveProvider(channels: 12, categories: 3)

        let cold = await world.sync.syncIfNeeded(accountID: account.id)
        XCTAssertEqual(cold, .synced(channels: true, guide: true))
        XCTAssertEqual(world.server.routesHit, ["player_api", "get_live_categories", "get_live_streams", "xmltv.php"])
        await printLog("cold start")

        let channels = try await world.store.channelCount(accountID: account.id)
        XCTAssertEqual(channels, 12)
        let status = try await world.store.status(for: account.id)
        XCTAssertEqual(status.maxConnections, 2)
        XCTAssertEqual(status.serverTimeZone, "Europe/London")
        XCTAssertEqual(status.epgETag, "\"guide-1\"")
        XCTAssertNotNil(status.epgCoversUntil)

        // Relaunch an hour later: everything comes from the cache.
        world.server.reset()
        await world.log.removeAll()
        world.advance(hours: 1)
        let warm = await world.sync.syncIfNeeded(accountID: account.id)
        XCTAssertEqual(warm, .upToDate)
        XCTAssertEqual(world.server.requests.count, 0)
        await printLog("warm start (1 h later)")
    }

    func testBrowsingTheGuideMakesNoRequests() async throws {
        let account = try world.addAccount()
        world.serveProvider(channels: 30, categories: 3)
        await world.sync.syncIfNeeded(accountID: account.id)
        world.server.reset()

        let store = world.store
        let categories = try await store.categories(accountID: account.id)
        XCTAssertEqual(categories.count, 3)
        for category in categories {
            let channels = try await store.channels(accountID: account.id, categoryID: category.id)
            let window = try await store.programmes(
                accountID: account.id, channelKeys: channels.map(\.guideKey),
                from: world.now, to: world.now.addingTimeInterval(3 * 3600)
            )
            XCTAssertEqual(window.count, channels.count)
            XCTAssertTrue(window.values.allSatisfy { $0.count == 6 })
        }
        XCTAssertEqual(world.server.requests.count, 0)
    }

    func testGuideOnlyRefreshUsesOneConditionalRequest() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        await world.sync.syncIfNeeded(accountID: account.id)
        world.server.reset()

        // 13 h later both are stale; set the channel list to 24 h so only the guide is due.
        world.settings.channelRefreshHours = 24
        world.advance(hours: 13)
        world.server.set("xmltv.php", .init(status: 304))
        let outcome = await world.sync.syncIfNeeded(accountID: account.id)
        XCTAssertEqual(outcome, .synced(channels: false, guide: true))
        XCTAssertEqual(world.server.routesHit, ["xmltv.php"])
        let request = world.server.requests[0]
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"guide-1\"")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Encoding"), "gzip")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Silo/1.0")
        // A 304 keeps the cached guide.
        let count = try await world.store.programmeCount(accountID: account.id)
        XCTAssertGreaterThan(count, 0)
    }

    func testRefreshNowIsLimitedToOncePerFiveMinutes() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        await world.sync.syncIfNeeded(accountID: account.id)
        world.server.reset()

        let first = await world.sync.refreshNow(accountID: account.id)
        XCTAssertEqual(first, .synced(channels: true, guide: true))
        XCTAssertEqual(world.server.requests.count, 4)
        world.server.reset()

        world.advance(hours: 2.0 / 60)
        let second = await world.sync.refreshNow(accountID: account.id)
        guard case .throttled = second else { return XCTFail("expected throttled, got \(second)") }
        XCTAssertEqual(world.server.requests.count, 0)
    }

    func testDuplicateTriggersShareOneSync() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        async let a = world.sync.syncIfNeeded(accountID: account.id)
        async let b = world.sync.syncIfNeeded(accountID: account.id)
        async let c = world.sync.syncIfNeeded(accountID: account.id)
        _ = await (a, b, c)
        XCTAssertLessThanOrEqual(world.server.requests.count, 4)
    }

    func testServerErrorsBackOffThenStop() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        world.server.set("player_api", .init(status: 503))

        let outcome = await world.sync.syncIfNeeded(accountID: account.id)
        XCTAssertEqual(outcome, .failed(.http(status: 503)))
        // One try plus three retries, waiting about 2 s, 8 s and 30 s.
        XCTAssertEqual(world.server.routesHit, Array(repeating: "player_api", count: 4))
        XCTAssertEqual(world.sleeps.count, 3)
        XCTAssertEqual(world.sleeps[0], 2, accuracy: 0.41)
        XCTAssertEqual(world.sleeps[1], 8, accuracy: 1.61)
        XCTAssertEqual(world.sleeps[2], 30, accuracy: 6.01)
        await printLog("failing provider")

        // With no channels yet, the account now stays quiet for 15 minutes
        // (`emptyAccountBackoff`).
        world.server.reset()
        world.advance(hours: 10.0 / 60)
        let later = await world.sync.syncIfNeeded(accountID: account.id)
        guard case .backingOff = later else { return XCTFail("expected backoff, got \(later)") }
        XCTAssertEqual(world.server.requests.count, 0)
        let status = try await world.store.status(for: account.id)
        XCTAssertEqual(status.lastError, "http:503")
    }

    func testRetryAfterIsHonoured() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        world.server.set("player_api",
                         .init(status: 429, headers: ["Retry-After": "17"]),
                         .init(body: IPTVFixtures.accountInfo(now: world.now)))
        let outcome = await world.sync.syncIfNeeded(accountID: account.id)
        XCTAssertEqual(outcome, .synced(channels: true, guide: true))
        XCTAssertEqual(world.sleeps, [17])
    }

    func testNoRetryForClientErrorsOrBadLogins() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        world.server.set("player_api", .init(body: Data(#"{"user_info":{"auth":0}}"#.utf8)))
        let outcome = await world.sync.syncIfNeeded(accountID: account.id)
        XCTAssertEqual(outcome, .failed(.notAuthorized(status: nil)))
        XCTAssertEqual(world.server.requests.count, 1)
        XCTAssertTrue(world.sleeps.isEmpty)
    }

    func testGzipGuideIsImported() async throws {
        let account = try world.addAccount()
        world.serveProvider(channels: 5)
        let xml = Data(IPTVFixtures.xmltv(channels: 5, from: world.now.addingTimeInterval(-3600), hours: 24).utf8)
        world.server.set("xmltv.php", .init(body: IPTVFixtures.gzip(xml)))
        await world.sync.syncIfNeeded(accountID: account.id)
        let count = try await world.store.programmeCount(accountID: account.id)
        XCTAssertEqual(count, 5 * 48)
    }

    func testFallbackIsDebouncedAndCached() async throws {
        let account = try world.addAccount()
        world.serveProvider(channels: 3)
        await world.sync.syncIfNeeded(accountID: account.id)
        world.server.reset()

        let fallback = LiveTVGuideFallback(store: world.store, accounts: world.accounts, settings: world.settings,
                                           clients: world.clients, debounce: 0.05, now: { [box = world.clockBox] in box.now })
        let title = Data("Fallback show".utf8).base64EncodedString()
        let start = Int(world.now.timeIntervalSince1970) - 600
        world.server.set("get_short_epg", .init(body: Data("""
        {"epg_listings":[{"title":"\(title)","start_timestamp":"\(start)","stop_timestamp":"\(start + 3600)"}]}
        """.utf8)))
        // A channel with no XMLTV id and so no guide.
        let bare = IPTVChannel(accountID: account.id, streamID: 777, number: 999, name: "Bare", iconURL: nil,
                                 epgChannelID: nil, categoryID: "1", hasArchive: false, archiveDays: 0, isAdult: false)
        // A covered channel never triggers a request.
        let covered = try await world.store.channels(accountID: account.id, categoryID: "1")[0]
        let coveredFetched = await fallback.channelFocused(covered)
        XCTAssertFalse(coveredFetched)

        // Quick focus moves: only the last one counts.
        async let first = fallback.channelFocused(bare)
        try await Task.sleep(nanoseconds: 10_000_000)
        async let second = fallback.channelFocused(bare)
        let results = await [first, second]
        XCTAssertEqual(results.filter { $0 }.count, 1)
        XCTAssertEqual(world.server.routesHit, ["get_short_epg"])

        // Cached for the refresh interval.
        let again = await fallback.channelFocused(bare)
        XCTAssertFalse(again)
        XCTAssertEqual(world.server.requests.count, 1)
    }

    /// Settings › Update channel lists automatically (on, every 24 h): a fresh
    /// account fetches nothing and sets one wake-up for when it is due; once
    /// due, its channel list is fetched again; turned off, nothing is set.
    @MainActor
    func testChannelListsUpdateAutomaticallyWhenDue() async throws {
        let account = try world.addAccount()
        world.serveProvider()
        await world.sync.syncIfNeeded(accountID: account.id)
        world.server.reset()
        let world = self.world!
        let auto = LiveTVAutoUpdate(
            settings: world.settings, store: world.store, accounts: { [account.id] },
            sync: { _ = await world.sync.syncIfNeeded(accountID: $0) },
            now: { [box = world.clockBox] in box.now }, isInBackground: { false }
        )
        defer { auto.tabDisappeared() }

        auto.tabAppeared()
        for _ in 0..<300 where auto.nextCheck == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(world.server.requests.isEmpty, "nothing is due yet")
        let status = try await world.store.status(for: account.id)
        let synced = try XCTUnwrap(status.lastChannelSync)
        XCTAssertEqual(try XCTUnwrap(auto.nextCheck).timeIntervalSince(synced), 24 * 3600, accuracy: 1)

        world.advance(hours: 25)
        auto.checkNow()
        for _ in 0..<300 where !world.server.routesHit.contains("get_live_streams") {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(world.server.routesHit.contains("get_live_streams"), "the channel list was fetched again")

        world.settings.autoUpdateChannels = false
        auto.settingsChanged()
        XCTAssertNil(auto.nextCheck)
    }

    /// The parser drops other channels' and out-of-window programmes before
    /// decoding them, yet still keeps a channel matched by name in the same
    /// chunk as its programmes.
    func testImportFiltersEarlyAndKeepsNameMatches() async throws {
        let account = try world.addAccount()
        let from = world.now.addingTimeInterval(-3600)
        var xml = #"<?xml version="1.0" encoding="UTF-8"?><tv>"#
        xml += #"<channel id="wanted.uk"><display-name>Wanted</display-name></channel>"#
        xml += #"<channel id="other.uk"><display-name>Bare One HD</display-name></channel>"#
        xml += #"<channel id="nobody.uk"><display-name>Nobody</display-name></channel>"#
        for (channel, offset) in [("wanted.uk", 0.0), ("other.uk", 0), ("nobody.uk", 0), ("wanted.uk", 30 * 86_400)] {
            let start = from.addingTimeInterval(offset)
            let stop = start.addingTimeInterval(3600)
            xml += #"<programme start="\#(IPTVFixtures.xmltvStamp(start))" stop="\#(IPTVFixtures.xmltvStamp(stop))" "#
                + #"channel="\#(channel)"><title>Show</title><desc>About it</desc></programme>"#
        }
        xml += "</tv>"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("filter-\(UUID().uuidString).xml")
        try Data(xml.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let importer = XMLTVImporter(
            store: world.store, accountID: account.id,
            wantedKeys: ["wanted.uk"], namesWithoutGuideID: ["bareone": ["stream:777"]],
            window: DateInterval(start: from.addingTimeInterval(-86_400), end: from.addingTimeInterval(7 * 86_400)),
            timeOffset: 0
        )
        let result = try await importer.run(file: file)
        XCTAssertEqual(result.programmesWritten, 2) // wanted.uk now, and other.uk by name
        XCTAssertEqual(result.programmesSkipped, 2) // nobody.uk, and wanted.uk a month out
        XCTAssertEqual(result.channelsMatchedByName, 1)
    }

    /// Moving focus while the request is in flight learns nothing, so it must
    /// not record an empty fetch that blocks the channel for the interval.
    func testCancelledFallbackIsNotRemembered() async throws {
        let account = try world.addAccount()
        world.serveProvider(channels: 3)
        await world.sync.syncIfNeeded(accountID: account.id)
        world.server.reset()

        let fallback = LiveTVGuideFallback(store: world.store, accounts: world.accounts, settings: world.settings,
                                           clients: world.clients, debounce: 0.01, now: { [box = world.clockBox] in box.now })
        let title = Data("Fallback show".utf8).base64EncodedString()
        let start = Int(world.now.timeIntervalSince1970) - 600
        let body = Data("""
        {"epg_listings":[{"title":"\(title)","start_timestamp":"\(start)","stop_timestamp":"\(start + 3600)"}]}
        """.utf8)
        world.server.set("get_short_epg", .init(body: body, delay: 5))
        let bare = IPTVChannel(accountID: account.id, streamID: 777, number: 999, name: "Bare", iconURL: nil,
                                 epgChannelID: nil, categoryID: "1", hasArchive: false, archiveDays: 0, isAdult: false)

        async let inFlight = fallback.channelFocused(bare)
        while world.server.requests.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        await fallback.cancel()
        let cancelled = await inFlight
        XCTAssertFalse(cancelled)
        let remembered = try await world.store.lastFallbackFetch(accountID: account.id, streamID: 777)
        XCTAssertNil(remembered)

        // The next rest on the channel asks again and gets its listings.
        world.server.set("get_short_epg", .init(body: body))
        let fetched = await fallback.channelFocused(bare)
        XCTAssertTrue(fetched)
    }

    func testZapUsesOneConnectionAndClosesTheOldOne() async {
        let budget = LiveTVConnectionBudget()
        let closed = ClosedRecorder()
        let first = await budget.acquire(accountID: "a", streamID: 1, maxConnections: 1) { closed.append($0.streamID) }
        let second = await budget.acquire(accountID: "a", streamID: 2, maxConnections: 1) { closed.append($0.streamID) }
        XCTAssertEqual(closed.values, [1])
        let active = await budget.activeCount(accountID: "a")
        XCTAssertEqual(active, 1)
        let opened = await budget.opened
        XCTAssertEqual(opened, 2)
        XCTAssertNotEqual(first, second)
        let prewarmSingle = await budget.canPrewarm(accountID: "a", maxConnections: 1)
        XCTAssertFalse(prewarmSingle)
        let prewarmDouble = await budget.canPrewarm(accountID: "a", maxConnections: 2)
        XCTAssertTrue(prewarmDouble)
    }

    /// The guide's preview becomes the player's: a stream that later needs
    /// the slot closes it the player's way, and a slot already gone can't
    /// be handed on.
    func testAStreamHandedOverIsClosedByItsNewOwner() async {
        let budget = LiveTVConnectionBudget()
        let closed = ClosedRecorder()
        let preview = await budget.acquire(accountID: "a", streamID: 1, maxConnections: 1) { closed.append($0.streamID) }
        let kept = await budget.keep(preview) { closed.append($0.streamID * 100) }
        XCTAssertTrue(kept)
        _ = await budget.acquire(accountID: "a", streamID: 2, maxConnections: 1) { closed.append($0.streamID) }
        XCTAssertEqual(closed.values, [100])
        let gone = await budget.keep(preview) { _ in }
        XCTAssertFalse(gone)
    }

    /// A lease taken by a newer stream reads closed, so a caller that stores
    /// it late doesn't open over the account's limit.
    func testATakenLeaseReadsClosed() async {
        let budget = LiveTVConnectionBudget()
        let first = await budget.acquire(accountID: "a", streamID: 1, maxConnections: 1) { _ in }
        let firstOpen = await budget.isOpen(first)
        XCTAssertTrue(firstOpen)
        let second = await budget.acquire(accountID: "a", streamID: 2, maxConnections: 1) { _ in }
        let firstStillOpen = await budget.isOpen(first)
        let secondOpen = await budget.isOpen(second)
        XCTAssertFalse(firstStillOpen)
        XCTAssertTrue(secondOpen)
        await budget.release(second)
        let afterRelease = await budget.isOpen(second)
        XCTAssertFalse(afterRelease)
    }

    /// Browsing can't fill an account: closed previews still count for a
    /// while, two at most, until a minute has passed or the provider says
    /// they have gone.
    func testPreviewsWaitForClosedStreamsToClear() async {
        let budget = LiveTVConnectionBudget()
        let start = Date()
        func preview(_ id: Int) async {
            let lease = await budget.acquire(accountID: "a", streamID: id, maxConnections: 5) { _ in }
            await budget.release(lease, streamed: true, now: start)
        }
        func fits(after seconds: TimeInterval = 1) async -> Bool {
            await budget.previewFits(accountID: "a", maxConnections: 5, now: start.addingTimeInterval(seconds))
        }
        var fit = await fits()
        XCTAssertTrue(fit)
        await preview(1)
        fit = await fits()
        XCTAssertTrue(fit)
        await preview(2)
        fit = await fits()
        XCTAssertFalse(fit, "two closed and still counted")

        await budget.providerCounts(4, accountID: "a")
        fit = await fits()
        XCTAssertFalse(fit, "the provider still counts them")
        await budget.providerCounts(1, accountID: "a")
        fit = await fits()
        XCTAssertTrue(fit, "one has gone")

        await preview(3)
        fit = await fits()
        XCTAssertFalse(fit)
        fit = await fits(after: LiveTVConnectionBudget.lingerWindow + 1)
        XCTAssertTrue(fit, "a silent provider: they stop counting after a minute")
    }

    /// A slot handed back without a stream on it leaves nothing behind.
    func testAnUnusedSlotDoesNotLinger() async {
        let budget = LiveTVConnectionBudget()
        let lease = await budget.acquire(accountID: "a", streamID: 1, maxConnections: 1) { _ in }
        await budget.release(lease)
        await budget.release(lease, streamed: true)
        let closed = await budget.recentlyClosed(accountID: "a")
        XCTAssertEqual(closed, 0)
    }

    func testPreviewsLeaveAConnectionForThePlayer() {
        XCTAssertEqual([nil, 1, 2, 3, 5, 10].map(LiveTVConnectionBudget.previewAllowance(maxConnections:)), [1, 1, 1, 2, 2, 2])
    }

    func testRemovingAnAccountClearsItsSecrets() throws {
        let account = try world.addAccount()
        XCTAssertNotNil(world.accounts.credentials(for: account))
        world.accounts.remove(account.id)
        XCTAssertNil(world.keychain.password(for: account.id))
        XCTAssertTrue(world.accounts.accounts.isEmpty)
    }
}

final class ClosedRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Int] = []
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return _values }
    func append(_ v: Int) { lock.lock(); _values.append(v); lock.unlock() }
}
#endif
