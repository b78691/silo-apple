#if os(tvOS)
import XCTest
@testable import Silo

/// The cache stays responsive and the guide stays drawable on real-world
/// data: generation swaps without full-table rewrites, interrupted imports
/// cleaned up, repeated XMLTV programmes collapsed, settings applied.
final class LiveTVStabilityTests: XCTestCase {
    private var world: LiveTVTestWorld!
    private let t0 = Date(timeIntervalSince1970: 1_796_716_800)

    override func setUp() { world = LiveTVTestWorld() }
    override func tearDown() async throws { await world.tearDown() }

    private func programme(_ key: String, at minutes: Double, for length: Double, _ title: String,
                           source: LiveTVProgramme.Source = .xmltv) -> LiveTVProgramme {
        LiveTVProgramme(channelKey: key, start: t0.addingTimeInterval(minutes * 60),
                        stop: t0.addingTimeInterval((minutes + length) * 60), title: title, source: source)
    }

    // MARK: Listings ready to draw

    func testNormalisedDropsRepeatsTrimsOverlapsAndPrefersTheGuide() {
        let list = [
            programme("k", at: 30, for: 30, "B"),
            programme("k", at: 0, for: 30, "A"),
            programme("k", at: 0, for: 20, "A repeated"),
            programme("k", at: 50, for: 30, "C"),
            programme("k", at: 0, for: 60, "Fallback", source: .shortEPG),
            programme("k", at: 90, for: 0, "Empty"),
        ]
        let drawn = LiveTVProgramme.normalised(list)
        XCTAssertEqual(drawn.map(\.title), ["A", "B", "C"])
        // B overlapped C: it now ends where C starts.
        XCTAssertEqual(drawn[1].stop, t0.addingTimeInterval(50 * 60))
        XCTAssertEqual(Set(drawn.map(\.start)).count, drawn.count, "cells are identified by start")
    }

    func testNormalisedKeepsFallbackRowsWhenTheGuideHasNone() {
        let drawn = LiveTVProgramme.normalised([programme("k", at: 0, for: 30, "F", source: .shortEPG)])
        XCTAssertEqual(drawn.map(\.title), ["F"])
    }

    func testStoreReadsReturnNormalisedListings() async throws {
        let store = world.store
        let gen = await store.beginGuideImport()
        try await store.insertProgrammes([
            programme("k", at: 0, for: 30, "A"),
            programme("k", at: 0, for: 30, "A"),
            programme("k", at: 30, for: 30, "B"),
        ], accountID: "a", generation: gen)
        try await store.finishGuideImport(accountID: "a", generation: gen)
        let rows = try await store.programmes(accountID: "a", channelKeys: ["k"], from: t0, to: t0 + 7200)
        XCTAssertEqual(rows["k"]?.map(\.title), ["A", "B"])
    }

    // MARK: Generations

    func testFinishingAnImportReplacesOnlyThatAccountsGuide() async throws {
        let store = world.store
        let first = await store.beginGuideImport()
        try await store.insertProgrammes([programme("k", at: 0, for: 30, "Old A")], accountID: "a", generation: first)
        try await store.finishGuideImport(accountID: "a", generation: first)
        try await store.insertProgrammes([programme("k", at: 0, for: 30, "B")], accountID: "b", generation: first)
        try await store.finishGuideImport(accountID: "b", generation: first)

        let next = first + 1
        try await store.insertProgrammes([programme("k", at: 0, for: 30, "New A"), programme("k", at: 30, for: 30, "New A2")],
                                         accountID: "a", generation: next)
        try await store.finishGuideImport(accountID: "a", generation: next)

        let a = try await store.programmes(accountID: "a", channelKeys: ["k"], from: t0, to: t0 + 7200)
        XCTAssertEqual(a["k"]?.map(\.title), ["New A", "New A2"])
        let b = try await store.programmes(accountID: "b", channelKeys: ["k"], from: t0, to: t0 + 7200)
        XCTAssertEqual(b["k"]?.map(\.title), ["B"])
        let countA = try await store.programmeCount(accountID: "a")
        XCTAssertEqual(countA, 2, "the old generation's rows are gone")
    }

    func testRowsOfAnInterruptedImportAreCollected() async throws {
        let store = world.store
        let finished = await store.beginGuideImport()
        try await store.insertProgrammes([programme("k", at: 0, for: 30, "Kept")], accountID: "a", generation: finished)
        try await store.finishGuideImport(accountID: "a", generation: finished)

        // An import the app never finished (closed mid-way).
        let orphan = finished + 1
        try await store.insertProgrammes([programme("k", at: 30, for: 30, "Orphan")], accountID: "a", generation: orphan)
        let visible = try await store.programmeCount(accountID: "a")
        XCTAssertEqual(visible, 1, "unfinished rows are never visible")

        try await store.collectGuideGarbage(accountID: "a")
        // Making the orphan generation active now shows nothing: its rows were deleted.
        try await store.finishGuideImport(accountID: "a", generation: orphan)
        let after = try await store.programmeCount(accountID: "a")
        XCTAssertEqual(after, 0)
    }

    func testOldGenerationsAreDeletedAcrossSeveralBatches() async throws {
        let store = world.store
        let old = await store.beginGuideImport()
        let many = (0..<12_000).map { programme("k\($0 % 300)", at: Double($0 / 300) * 30, for: 30, "P\($0)") }
        for chunk in stride(from: 0, to: many.count, by: 2_000) {
            try await store.insertProgrammes(Array(many[chunk..<min(chunk + 2_000, many.count)]),
                                             accountID: "a", generation: old)
        }
        try await store.finishGuideImport(accountID: "a", generation: old)
        let before = try await store.programmeCount(accountID: "a")
        XCTAssertEqual(before, 12_000)

        let next = old + 1
        try await store.insertProgrammes([programme("k0", at: 0, for: 30, "New")], accountID: "a", generation: next)
        try await store.finishGuideImport(accountID: "a", generation: next)
        let after = try await store.programmeCount(accountID: "a")
        XCTAssertEqual(after, 1)
    }

    func testHasGuideAndKeysWithListings() async throws {
        let store = world.store
        let empty = try await store.hasGuide(accountID: "a")
        XCTAssertFalse(empty)
        let gen = await store.beginGuideImport()
        try await store.insertProgrammes([programme("x", at: 0, for: 30, "X")], accountID: "a", generation: gen)
        let unfinished = try await store.hasGuide(accountID: "a")
        XCTAssertFalse(unfinished)
        try await store.finishGuideImport(accountID: "a", generation: gen)
        let has = try await store.hasGuide(accountID: "a")
        XCTAssertTrue(has)
        let keys = try await store.keysWithListings(accountID: "a", keys: ["x", "y"])
        XCTAssertEqual(keys, ["x"])
    }

    func testRemovingAnAccountDropsItsListings() async throws {
        let store = world.store
        let gen = await store.beginGuideImport()
        try await store.insertProgrammes([programme("x", at: 0, for: 30, "X")], accountID: "a", generation: gen)
        try await store.finishGuideImport(accountID: "a", generation: gen)
        try await store.removeAccount("a")
        let count = try await store.programmeCount(accountID: "a")
        XCTAssertEqual(count, 0)
        let has = try await store.hasGuide(accountID: "a")
        XCTAssertFalse(has)
    }

    // MARK: Lineup order and the Channels settings

    func testLineupKeepsTheProvidersOrder() async throws {
        let streams = [
            XtreamLiveStream(streamID: 3, number: 30, name: "Third", categoryID: "1"),
            XtreamLiveStream(streamID: 1, number: 10, name: "First", categoryID: "1"),
            XtreamLiveStream(streamID: 2, number: 20, name: "Second", categoryID: "1"),
        ]
        try await world.store.replaceLineup(accountID: "a", categories: [XtreamCategory(id: "1", name: "G")],
                                            streams: streams, batchSize: 2)
        let group = try await world.store.channels(accountID: "a", categoryID: "1")
        XCTAssertEqual(group.map(\.streamID), [3, 1, 2])
        let all = try await world.store.allChannels(accountID: "a")
        XCTAssertEqual(all.map(\.streamID), [3, 1, 2])
    }

    func testArrangedSortsAndNumbers() {
        func channel(_ id: Int, _ number: Int, _ name: String) -> LiveTVChannel {
            LiveTVChannel(accountID: "a", streamID: id, number: number, name: name, iconURL: nil, epgChannelID: nil,
                          categoryID: "1", hasArchive: false, archiveDays: 0, isAdult: false)
        }
        let list = [channel(1, 30, "UK: Zeta HD"), channel(2, 10, "UK: alpha"), channel(3, 20, "UK: Beta")]
        typealias Source = LiveTVStoreGuideSource
        XCTAssertEqual(Source.arranged(list, order: .provider, numbering: .provider).map(\.streamID), [1, 2, 3])
        XCTAssertEqual(Source.arranged(list, order: .number, numbering: .provider).map(\.streamID), [2, 3, 1])
        XCTAssertEqual(Source.arranged(list, order: .name, numbering: .provider).map(\.streamID), [2, 3, 1])
        let sequential = Source.arranged(list, order: .provider, numbering: .sequential)
        XCTAssertEqual(sequential.map(\.number), [1, 2, 3])
    }

    func testGuideNameMatchingIgnoresQualityTagsAndPunctuation() {
        XCTAssertEqual(XMLTVImporter.normalisedName("BBC One HD"), "bbcone")
        XCTAssertEqual(XMLTVImporter.normalisedName("UK: Sky Sports Main-Event FHD"), "ukskysportsmainevent")
        XCTAssertEqual(XMLTVImporter.normalisedName("Channel 4 +1"), "channel41")
        XCTAssertEqual(XMLTVImporter.normalisedName("Sd Hdtv"), "hdtv")
    }

    func testFrameRatesSnapToPanelRates() {
        XCTAssertEqual(LiveTVDisplayCriteria.snapped(25), 25)
        XCTAssertEqual(LiveTVDisplayCriteria.snapped(50.0), 50)
        XCTAssertEqual(LiveTVDisplayCriteria.snapped(29.97003), 29.97)
        XCTAssertEqual(LiveTVDisplayCriteria.snapped(23.976025), 23.976)
        XCTAssertEqual(LiveTVDisplayCriteria.snapped(59.94006), 59.94)
        XCTAssertNil(LiveTVDisplayCriteria.snapped(0), "unknown rate: leave the TV alone")
        XCTAssertNil(LiveTVDisplayCriteria.snapped(47), "odd rate: no guess")
        XCTAssertNil(LiveTVDisplayCriteria.snapped(.nan))
    }

    func testChannelNamesAreWorkedOutOnceAndStayTheSame() {
        XCTAssertEqual(LiveTVChannelStyle.displayName("UK: BBC One HD"), "BBC One")
        XCTAssertEqual(LiveTVChannelStyle.displayName("UK: BBC One HD"), "BBC One")
        XCTAssertEqual(LiveTVChannelNames.make("Channel 4").mono, "C4")
        XCTAssertEqual(LiveTVChannelNames.make("UK | Sky Sports 4K").qualityBadge, "4K")
        XCTAssertNil(LiveTVChannelNames.make("Dave").qualityBadge)
    }
}
#endif
