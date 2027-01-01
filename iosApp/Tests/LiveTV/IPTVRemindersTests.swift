#if os(tvOS)
import XCTest
@testable import Silo

/// Reminders that follow the guide: moved programmes and whole series.
@MainActor
final class IPTVRemindersTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_796_716_800)
    private let channelKey = LiveTVReminders.channelKey("a", 7)

    private func channel(account: String = "a") -> IPTVChannel {
        IPTVChannel(accountID: account, streamID: 7, number: 7, name: "Seven", iconURL: nil, epgChannelID: "seven",
                    categoryID: nil, hasArchive: false, archiveDays: 0, isAdult: false)
    }

    private func show(_ title: String, at minutes: Double, for length: Double = 30) -> LiveTVProgramme {
        LiveTVProgramme(channelKey: "seven", start: t0.addingTimeInterval(minutes * 60),
                        stop: t0.addingTimeInterval((minutes + length) * 60), title: title)
    }

    private func reminder(_ p: LiveTVProgramme, series: Bool? = nil) -> LiveTVReminder {
        LiveTVReminder(accountID: "a", streamID: 7, channelName: "Seven", title: p.title, start: p.start, stop: p.stop, fromSeries: series)
    }

    private func series(_ title: String) -> IPTVSeriesReminder {
        IPTVSeriesReminder(accountID: "a", streamID: 7, channelName: "Seven", title: title)
    }

    private func plan(_ reminders: [LiveTVReminder] = [], _ series: [IPTVSeriesReminder] = [], skipped: Set<String> = [],
                      _ list: [LiveTVProgramme]) -> [Double] {
        LiveTVReminders.plan(reminders: reminders, series: series, skipped: skipped, listings: [channelKey: list], now: t0)
            .map { $0.start.timeIntervalSince(t0) / 60 }
    }

    func testAMovedProgrammeTakesItsReminderAlong() {
        let set = [reminder(show("Match", at: 60))]
        XCTAssertEqual(plan(set, [], [show("News", at: 60), show("Match", at: 90)]), [90])
        XCTAssertEqual(plan(set, [], [show("Match", at: 60), show("Match", at: 90)]), [60], "still where it was")
        XCTAssertEqual(plan(set, [], [show("News", at: 60), show("Match", at: 1440)]), [60], "tomorrow's is another showing")
        XCTAssertEqual(plan(set, [], []), [60], "no listings: kept as it is")
    }

    func testASeriesRemindsOfEveryShowing() {
        let list = [show("Drama", at: -10), show("New: Drama", at: 120), show("News", at: 150), show("Drama S2 E5", at: 1440)]
        XCTAssertEqual(plan([], [series("Drama")], list), [120, 1440], "not the one already on")
        let skipped = reminder(show("Drama", at: 120)).id
        XCTAssertEqual(plan([], [series("Drama")], skipped: [skipped], list), [1440])
    }

    func testADoubleBillRemindsOnce() {
        XCTAssertEqual(plan([], [series("Comedy")], [show("Comedy", at: 60), show("Comedy", at: 90), show("Comedy", at: 300)]), [60, 300])
    }

    func testASeriesDropsAShowingTheGuideNoLongerHas() {
        let old = [reminder(show("Drama", at: 60), series: true)]
        XCTAssertEqual(plan(old, [series("Drama")], [show("News", at: 60)]), [])
        XCTAssertEqual(plan(old, [series("Drama")], []), [60])
    }

    func testEpisodeNumbersAndMarkersDontSplitASeries() {
        for title in ["The Office", "the office", "New: The Office", "The Office S03E12", "The Office (S3 Ep12) The Merger"] {
            XCTAssertEqual(IPTVSeriesReminder.key(title), "the office", title)
        }
        XCTAssertNotEqual(IPTVSeriesReminder.key("The Office Live"), "the office")
        XCTAssertEqual(IPTVSeriesReminder.name("S4C News"), "S4C News")
    }

    func testRemindersSavedBeforeSeriesStillLoad() throws {
        let old = Data(#"[{"accountID":"a","streamID":7,"channelName":"Seven","title":"Show","start":0,"stop":60}]"#.utf8)
        let decoded = try JSONDecoder().decode([LiveTVReminder].self, from: old)
        XCTAssertNil(decoded.first?.fromSeries)
    }

    func testAnAnnouncementNobodyAnsweredGoesStale() {
        let world = LiveTVTestWorld()
        addTeardownBlock { await world.tearDown() }
        var clock = t0
        let reminders = LiveTVReminders(settings: world.settings, now: { clock })
        reminders.toggle(channel: channel(), programme: show("Show", at: 10))
        clock = t0.addingTimeInterval(600)
        reminders.check()
        XCTAssertEqual(reminders.due?.title, "Show")
        clock = t0.addingTimeInterval(600 + LiveTVReminders.grace + 1)
        reminders.check()
        XCTAssertNil(reminders.due, "it started a while ago")
    }

    func testLeavingTheTabTakesTheAnnouncementAway() {
        let world = LiveTVTestWorld()
        addTeardownBlock { await world.tearDown() }
        let reminders = LiveTVReminders(settings: world.settings, now: { self.t0 })
        reminders.toggle(channel: channel(), programme: show("Show", at: 0.2))
        reminders.check()
        XCTAssertNotNil(reminders.due)
        reminders.stopClock()
        XCTAssertNil(reminders.due)
    }

    func testASeriesFollowsTheStoredGuideAndOneShowingCanBeSkipped() async throws {
        let world = LiveTVTestWorld()
        addTeardownBlock { await world.tearDown() }
        let account = try world.addAccount()
        try await world.store.replaceLineup(
            accountID: account.id, categories: [XtreamCategory(id: "1", name: "UK")],
            streams: [XtreamLiveStream(streamID: 7, number: 7, name: "Seven", epgChannelID: "seven", categoryID: "1")]
        )
        let gen = await world.store.beginGuideImport()
        try await world.store.insertProgrammes([show("Drama", at: 60), show("Drama", at: 1500), show("News", at: 90)],
                                               accountID: account.id, generation: gen)
        try await world.store.finishGuideImport(accountID: account.id, generation: gen)

        let reminders = LiveTVReminders(settings: world.settings, now: { self.t0 })
        let seven = channel(account: account.id)
        reminders.toggleSeries(channel: seven, programme: show("Drama", at: 60))
        await reminders.refresh(store: world.store)
        XCTAssertEqual(reminders.reminders.count, 2)
        XCTAssertTrue(reminders.isSeriesSet(channel: seven, programme: show("Drama", at: 1500)))

        reminders.cancel(try XCTUnwrap(reminders.reminders.first))
        await reminders.refresh(store: world.store)
        XCTAssertEqual(reminders.reminders.map(\.start), [show("Drama", at: 1500).start], "the skipped one stays away")

        let reloaded = LiveTVReminders(settings: world.settings, now: { self.t0 })
        XCTAssertEqual(reloaded.series, reminders.series)
        reloaded.toggleSeries(channel: seven, programme: show("Drama", at: 60))
        XCTAssertTrue(reloaded.reminders.isEmpty)
        XCTAssertTrue(reloaded.series.isEmpty)
    }
}
#endif
