#if os(tvOS)
import XCTest
@testable import Silo

final class LiveTVStoreTests: XCTestCase {
    private var world: LiveTVTestWorld!

    override func setUp() { world = LiveTVTestWorld() }
    override func tearDown() async throws { await world.tearDown() }

    private func streams() throws -> [XtreamLiveStream] {
        try JSONDecoder().decode([XtreamLiveStream].self, from: LiveTVFixtures.streams(9, categories: 3))
    }

    private func categories() throws -> [XtreamCategory] {
        try JSONDecoder().decode([XtreamCategory].self, from: LiveTVFixtures.categories(3))
    }

    func testLineupReplaceAndCounts() async throws {
        let store = world.store
        try await store.replaceLineup(accountID: "a", categories: categories(), streams: streams(), batchSize: 4)
        let cats = try await store.categories(accountID: "a")
        XCTAssertEqual(cats.map(\.name), ["UK | Group 1", "UK | Group 2", "UK | Group 3"])
        XCTAssertEqual(cats.map(\.channelCount), [3, 3, 3])
        let first = try await store.channels(accountID: "a", categoryID: "1")
        XCTAssertEqual(first.map(\.number), [101, 104, 107])
        XCTAssertEqual(first[0].guideKey, "ch0.uk")

        // A smaller lineup replaces the old one completely.
        try await store.replaceLineup(accountID: "a", categories: Array(categories().prefix(1)),
                                      streams: Array(streams().prefix(2)))
        let total = try await store.channelCount(accountID: "a")
        XCTAssertEqual(total, 2)
        let afterCats = try await store.categories(accountID: "a")
        XCTAssertEqual(afterCats.count, 1)

        let favourites = try await store.channels(accountID: "a", streamIDs: [10_001, 10_000, 99])
        XCTAssertEqual(favourites.map(\.streamID), [10_001, 10_000])
    }

    func testGuideQueriesOnlyTheWindow() async throws {
        let store = world.store
        let t0 = Date(timeIntervalSince1970: 1_796_716_800)
        let gen = await store.beginGuideImport()
        let programmes = (0..<48).map { i in
            LiveTVProgramme(channelKey: "ch0.uk", start: t0.addingTimeInterval(Double(i) * 1800),
                            stop: t0.addingTimeInterval(Double(i + 1) * 1800), title: "P\(i)")
        }
        try await store.insertProgrammes(programmes, accountID: "a", generation: gen)
        // Not visible until the import finishes.
        let before = try await store.programmes(accountID: "a", channelKeys: ["ch0.uk"], from: t0, to: t0.addingTimeInterval(7200))
        XCTAssertTrue(before.isEmpty)
        try await store.finishGuideImport(accountID: "a", generation: gen)

        let window = try await store.programmes(accountID: "a", channelKeys: ["ch0.uk", "none"],
                                                from: t0.addingTimeInterval(900), to: t0.addingTimeInterval(3600))
        // 08:15–09:00 overlaps P0 (08:00–08:30) and P1 (08:30–09:00).
        XCTAssertEqual(window["ch0.uk"]?.map(\.title), ["P0", "P1"])
        XCTAssertNil(window["none"])
        let end = try await store.guideCoverageEnd(accountID: "a")
        XCTAssertEqual(end, t0.addingTimeInterval(48 * 1800))
    }

    func testAbandonedImportKeepsTheOldGuide() async throws {
        let store = world.store
        let t0 = Date(timeIntervalSince1970: 1_796_716_800)
        let old = await store.beginGuideImport()
        try await store.insertProgrammes([LiveTVProgramme(channelKey: "k", start: t0, stop: t0 + 1800, title: "Old")],
                                         accountID: "a", generation: old)
        try await store.finishGuideImport(accountID: "a", generation: old)

        let next = old + 1
        try await store.insertProgrammes([LiveTVProgramme(channelKey: "k", start: t0, stop: t0 + 1800, title: "New")],
                                         accountID: "a", generation: next)
        try await store.abandonGuideImport(accountID: "a", generation: next)
        let rows = try await store.programmes(accountID: "a", channelKeys: ["k"], from: t0, to: t0 + 60)
        XCTAssertEqual(rows["k"]?.map(\.title), ["Old"])

        // A finished import replaces it.
        try await store.insertProgrammes([LiveTVProgramme(channelKey: "k", start: t0, stop: t0 + 1800, title: "New")],
                                         accountID: "a", generation: next)
        try await store.finishGuideImport(accountID: "a", generation: next)
        let replaced = try await store.programmes(accountID: "a", channelKeys: ["k"], from: t0, to: t0 + 60)
        XCTAssertEqual(replaced["k"]?.map(\.title), ["New"])
    }

    func testFallbackListingsSurviveAGuideThatDoesNotCoverTheChannel() async throws {
        let store = world.store
        let t0 = Date(timeIntervalSince1970: 1_796_716_800)
        try await store.replaceFallbackListings(
            [LiveTVProgramme(channelKey: "stream:5", start: t0, stop: t0 + 3600, title: "Fallback", source: .shortEPG)],
            accountID: "a", streamID: 5, channelKey: "stream:5", fetchedAt: t0
        )
        let gen = await store.beginGuideImport()
        try await store.insertProgrammes([LiveTVProgramme(channelKey: "other", start: t0, stop: t0 + 60, title: "X")],
                                         accountID: "a", generation: gen)
        try await store.finishGuideImport(accountID: "a", generation: gen)
        let has = try await store.hasListings(accountID: "a", channelKey: "stream:5", from: t0, to: t0 + 60)
        XCTAssertTrue(has)
        let fetched = try await store.lastFallbackFetch(accountID: "a", streamID: 5)
        XCTAssertEqual(fetched, t0)
    }

    func testStatusRoundTrip() async throws {
        let store = world.store
        let t0 = Date(timeIntervalSince1970: 1_796_716_800)
        try await store.updateStatus("a") { s in
            s.status = "Active"
            s.maxConnections = 2
            s.lastEPGSync = t0
            s.epgETag = "\"x\""
            s.serverClockOffset = 3.5
        }
        let s = try await store.status(for: "a")
        XCTAssertEqual(s.status, "Active")
        XCTAssertEqual(s.maxConnections, 2)
        XCTAssertEqual(s.lastEPGSync, t0)
        XCTAssertEqual(s.epgETag, "\"x\"")
        XCTAssertEqual(s.serverClockOffset, 3.5)
        let other = try await store.status(for: "b")
        XCTAssertNil(other.lastEPGSync)
    }

    func testCorruptFileIsRebuilt() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("corrupt-\(UUID().uuidString).sqlite").path
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        try Data(repeating: 0xAB, count: 8192).write(to: URL(fileURLWithPath: path))
        let store = LiveTVStore(path: path)
        try await store.replaceLineup(accountID: "a", categories: categories(), streams: streams())
        let count = try await store.channelCount(accountID: "a")
        XCTAssertEqual(count, 9)
    }
}

final class LiveTVRefreshPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_716_800)

    func testIntervalsHaveASixHourFloor() {
        let policy = LiveTVRefreshPolicy(channelHours: 1, epgHours: 2)
        XCTAssertEqual(policy.channelInterval, 6 * 3600)
        XCTAssertEqual(policy.epgInterval, 6 * 3600)
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: "policy.\(UUID().uuidString)")!)
        settings.channelRefreshHours = 2
        settings.epgRefreshHours = 3
        XCTAssertEqual(settings.channelRefreshHours, 6)
        XCTAssertEqual(settings.epgRefreshHours, 12)
    }

    /// Channel lists update automatically every 24 h unless chosen otherwise;
    /// turned off, only an account with no channels fetches them.
    func testChannelListAutoUpdate() {
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: "policy.\(UUID().uuidString)")!)
        XCTAssertTrue(settings.autoUpdateChannels)
        XCTAssertEqual(settings.channelRefreshHours, 24)

        var status = LiveTVAccountStatus(accountID: "a")
        status.lastChannelSync = now.addingTimeInterval(-25 * 3600)
        let on = LiveTVRefreshPolicy(settings: settings)
        XCTAssertTrue(on.needsChannelSync(status, hasChannels: true, now: now))
        XCTAssertEqual(on.nextChannelSync(status), now.addingTimeInterval(-3600))

        settings.channelRefreshHours = 48
        XCTAssertFalse(LiveTVRefreshPolicy(settings: settings).needsChannelSync(status, hasChannels: true, now: now))

        settings.autoUpdateChannels = false
        let off = LiveTVRefreshPolicy(settings: settings)
        status.lastChannelSync = now.addingTimeInterval(-30 * 86_400)
        XCTAssertFalse(off.needsChannelSync(status, hasChannels: true, now: now))
        XCTAssertNil(off.nextChannelSync(status))
        XCTAssertTrue(off.needsChannelSync(status, hasChannels: false, now: now), "a first sync still runs")
    }

    func testFreshCacheNeedsNothing() {
        let policy = LiveTVRefreshPolicy(channelHours: 12, epgHours: 12)
        var s = LiveTVAccountStatus(accountID: "a")
        s.lastChannelSync = now.addingTimeInterval(-3600)
        s.lastEPGSync = now.addingTimeInterval(-3600)
        s.epgCoversUntil = now.addingTimeInterval(3 * 86_400)
        XCTAssertFalse(policy.needsChannelSync(s, hasChannels: true, now: now))
        XCTAssertFalse(policy.needsGuideSync(s, hasGuide: true, now: now))
        // A purged cache is rebuilt whatever the timestamps say.
        XCTAssertTrue(policy.needsChannelSync(s, hasChannels: false, now: now))
        XCTAssertTrue(policy.needsGuideSync(s, hasGuide: false, now: now))
    }

    func testGuideRunningOutRefreshesEarlyButNotUnderSixHours() {
        let policy = LiveTVRefreshPolicy(channelHours: 12, epgHours: 24)
        var s = LiveTVAccountStatus(accountID: "a")
        s.lastEPGSync = now.addingTimeInterval(-2 * 3600)
        s.epgCoversUntil = now.addingTimeInterval(10 * 3600)
        XCTAssertFalse(policy.needsGuideSync(s, hasGuide: true, now: now))
        s.lastEPGSync = now.addingTimeInterval(-7 * 3600)
        XCTAssertTrue(policy.needsGuideSync(s, hasGuide: true, now: now))
    }

    func testManualRefreshCooldown() {
        let policy = LiveTVRefreshPolicy(channelHours: 12, epgHours: 12)
        var s = LiveTVAccountStatus(accountID: "a")
        XCTAssertNil(policy.manualRefreshAvailable(s, now: now))
        s.lastManualRefresh = now.addingTimeInterval(-60)
        XCTAssertEqual(policy.manualRefreshAvailable(s, now: now), now.addingTimeInterval(240))
        s.lastManualRefresh = now.addingTimeInterval(-301)
        XCTAssertNil(policy.manualRefreshAvailable(s, now: now))
    }

    func testFailureBackoffIsShortWhileTheAccountHasNoChannels() {
        let policy = LiveTVRefreshPolicy(channelHours: 12, epgHours: 6)
        XCTAssertEqual(policy.backoffAfterFailure(now: now, hasChannels: true), now.addingTimeInterval(6 * 3600))
        XCTAssertEqual(policy.backoffAfterFailure(now: now, hasChannels: false), now.addingTimeInterval(15 * 60))
    }

    func testRetryDelays() {
        let retry = LiveTVRetryPolicy()
        XCTAssertEqual(retry.delay(beforeRetry: 0, retryAfter: nil, random: 0.5), 2)
        XCTAssertEqual(retry.delay(beforeRetry: 1, retryAfter: nil, random: 0.5), 8)
        XCTAssertEqual(retry.delay(beforeRetry: 2, retryAfter: nil, random: 0.5), 30)
        XCTAssertNil(retry.delay(beforeRetry: 3, retryAfter: nil, random: 0.5))
        XCTAssertEqual(retry.delay(beforeRetry: 0, retryAfter: nil, random: 1)!, 2.4, accuracy: 0.0001)
        XCTAssertEqual(retry.delay(beforeRetry: 0, retryAfter: 17, random: 0.5), 17)
        XCTAssertNil(retry.delay(beforeRetry: 0, retryAfter: 3600, random: 0.5))
        XCTAssertTrue(retry.isRetryable(status: 503))
        XCTAssertTrue(retry.isRetryable(status: 429))
        XCTAssertFalse(retry.isRetryable(status: 404))
        XCTAssertFalse(retry.isRetryable(status: 401))
        // Transport errors: timeouts only (AGENTS.md 1.4).
        XCTAssertTrue(retry.isRetryable(error: URLError(.timedOut)))
        for code: URLError.Code in [.notConnectedToInternet, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost] {
            XCTAssertFalse(retry.isRetryable(error: URLError(code)), "\(code)")
        }
    }
}
#endif
