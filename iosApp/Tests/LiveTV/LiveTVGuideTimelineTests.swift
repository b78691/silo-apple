#if os(tvOS)
import XCTest
@testable import Silo

/// Today's guide opens on now and scrolls back two days (catch-up); the
/// clock on a logo marks channels whose programmes can be replayed.
final class LiveTVGuideTimelineTests: XCTestCase {
    private final class EmptySource: LiveTVGuideSource, @unchecked Sendable {
        let accountID = "a"
        func categories() async -> [LiveTVGuideCategory] { [] }
        func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel] { [] }
        func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] { [:] }
        func isFavourite(_ channel: LiveTVChannel) -> Bool { false }
        func setFavourite(_ channel: LiveTVChannel, _ value: Bool) {}
        func lastFormat(of channel: LiveTVChannel) -> (video: String?, audio: String?) { (nil, nil) }
    }

    private let now = Date(timeIntervalSince1970: 1_796_717_700)

    @MainActor
    func testTodayOpensOnNowWithTwoDaysToTheLeft() async {
        let now = self.now
        let model = LiveTVGuideModel(source: EmptySource(), clock: { now })
        let anchor = LiveTVGuideLayout.origin(for: now)
        let day = CGFloat(24 * 60) * model.layout.pointsPerMinute
        XCTAssertEqual(model.anchor, anchor)
        XCTAssertEqual(model.layout.origin, anchor.addingTimeInterval(-2 * 86_400))
        XCTAssertEqual(model.scrollX, model.homeScrollX)
        XCTAssertEqual(model.homeScrollX, 2 * day, accuracy: 0.5)
        XCTAssertEqual(model.visibleDate.timeIntervalSince(anchor), 0, accuracy: 1)

        // ‹ goes back a day at a time on Today's timeline, no further than two.
        await model.shiftDay(by: -1)
        XCTAssertEqual(model.dayOffset, 0)
        XCTAssertEqual(model.scrollX, day, accuracy: 0.5)
        XCTAssertEqual(model.visibleDate.timeIntervalSince(anchor), -86_400, accuracy: 1)
        await model.shiftDay(by: -1)
        XCTAssertEqual(model.scrollX, 0, accuracy: 0.5)
        await model.shiftDay(by: -1)
        XCTAssertEqual(model.scrollX, 0, accuracy: 0.5)
        XCTAssertEqual(model.dayOffset, 0)

        // › comes back to now, then pages to tomorrow.
        await model.shiftDay(by: 1)
        await model.shiftDay(by: 1)
        XCTAssertEqual(model.scrollX, model.homeScrollX, accuracy: 0.5)
        XCTAssertEqual(model.dayOffset, 0)
        await model.shiftDay(by: 1)
        XCTAssertEqual(model.dayOffset, 1)
        XCTAssertEqual(model.layout.origin, anchor.addingTimeInterval(86_400))
        XCTAssertEqual(model.scrollX, 0, accuracy: 0.5)

        // Jump to Now: Today again, on now.
        await model.jumpToNow()
        XCTAssertEqual(model.dayOffset, 0)
        XCTAssertEqual(model.scrollX, model.homeScrollX, accuracy: 0.5)
    }

    func testTheGuideKeepsTwoDaysOfThePastByDefault() {
        let name = "org.silo.livetv.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: name) }
        XCTAssertEqual(LiveTVSettings(defaults: UserDefaults(suiteName: name)!).epgPastDays, 2)
    }

    @MainActor
    func testTheCatchUpClockShowsOnlyForReplayableChannels() {
        let name = "org.silo.livetv.test.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: name) }
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: name)!)
        func channel(archive: Bool, days: Int) -> LiveTVChannel {
            LiveTVChannel(accountID: "a", streamID: 1, number: 1, name: "One", iconURL: nil, epgChannelID: "x",
                          categoryID: "1", hasArchive: archive, archiveDays: days, isAdult: false)
        }
        XCTAssertTrue(LiveTVEPGGrid.showsCatchUp(channel(archive: true, days: 3), settings: settings))
        XCTAssertFalse(LiveTVEPGGrid.showsCatchUp(channel(archive: true, days: 0), settings: settings))
        XCTAssertFalse(LiveTVEPGGrid.showsCatchUp(channel(archive: false, days: 3), settings: settings))
        settings.catchUpEnabled = false
        XCTAssertFalse(LiveTVEPGGrid.showsCatchUp(channel(archive: true, days: 3), settings: settings))
    }
}
#endif
