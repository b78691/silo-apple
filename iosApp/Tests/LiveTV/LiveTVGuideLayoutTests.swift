#if os(tvOS)
import XCTest
@testable import Silo

final class LiveTVGuideLayoutTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    private func date(_ h: Int, _ m: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: h, minute: m))!
    }

    func testOriginIsTheHalfHourAtOrBeforeNow() {
        XCTAssertEqual(LiveTVGuideLayout.origin(for: date(7, 13), calendar: calendar), date(7, 0))
        XCTAssertEqual(LiveTVGuideLayout.origin(for: date(7, 45), calendar: calendar), date(7, 30))
        XCTAssertEqual(LiveTVGuideLayout.origin(for: date(8, 0), calendar: calendar), date(8, 0))
    }

    func testThirtyMinutesIs288Points() {
        let layout = LiveTVGuideLayout(origin: date(7, 0))
        XCTAssertEqual(layout.x(for: date(7, 30)), 288, accuracy: 0.001)
        XCTAssertEqual(layout.x(for: date(7, 13)), 124.8, accuracy: 0.001) // the design's now-line
        XCTAssertEqual(layout.date(atX: 288), date(7, 30))
    }

    func testCellsMatchTheDesign() {
        let layout = LiveTVGuideLayout(origin: date(7, 0))
        // Frasier 07:10–07:40: left 10 × 9.6 = 96, width 30 × 9.6 − 8 = 280.
        let frasier = layout.cell(start: date(7, 10), stop: date(7, 40))!
        XCTAssertEqual(frasier.x, 96, accuracy: 0.001)
        XCTAssertEqual(frasier.width, 280, accuracy: 0.001)
        XCTAssertFalse(frasier.startsBeforeWindow)
        // Breakfast 06:00–09:15 starts before the window: clipped at 0, chevron.
        let breakfast = layout.cell(start: date(6, 0), stop: date(9, 15))!
        XCTAssertEqual(breakfast.x, 0, accuracy: 0.001)
        XCTAssertEqual(breakfast.width, 1288, accuracy: 0.001)
        XCTAssertTrue(breakfast.startsBeforeWindow)
        // Ended before the window: no cell.
        XCTAssertNil(layout.cell(start: date(6, 0), stop: date(7, 0)))
    }

    func testStatusAndProgress() {
        let now = date(7, 13)
        XCTAssertEqual(LiveTVGuideLayout.status(start: date(6, 0), stop: date(7, 0), now: now), .past)
        XCTAssertEqual(LiveTVGuideLayout.status(start: date(7, 10), stop: date(7, 40), now: now), .live)
        XCTAssertEqual(LiveTVGuideLayout.status(start: date(7, 40), stop: date(8, 10), now: now), .upcoming)
        XCTAssertEqual(LiveTVGuideLayout.progress(start: date(7, 10), stop: date(7, 40), now: now), 0.1, accuracy: 0.0001)
    }

    func testTicksEveryHalfHour() {
        let layout = LiveTVGuideLayout(origin: date(7, 0))
        let ticks = layout.ticks(width: 1500)
        XCTAssertEqual(ticks.count, 6)
        for (index, tick) in ticks.enumerated() { XCTAssertEqual(tick.x, CGFloat(index) * 288, accuracy: 0.001) }
        XCTAssertEqual(ticks.last?.date, date(9, 30))
    }

    func testScrollKeepsTheFocusedCellInView() {
        // Visible track 1200 pt with a 180 pt fade: usable up to 1020.
        XCTAssertEqual(LiveTVGuideLayout.scroll(toShow: 100, width: 200, viewport: 1200, current: 0), 0)
        // A cell ending past the usable edge scrolls just enough.
        XCTAssertEqual(LiveTVGuideLayout.scroll(toShow: 900, width: 300, viewport: 1200, current: 0), 180)
        // A cell left of the view scrolls back to its start.
        XCTAssertEqual(LiveTVGuideLayout.scroll(toShow: 300, width: 200, viewport: 1200, current: 600), 300)
        // A cell wider than the view brings its start into view.
        XCTAssertEqual(LiveTVGuideLayout.scroll(toShow: 2000, width: 5000, viewport: 1200, current: 0), 2000)
    }

    func testFormatting() {
        XCTAssertEqual(LiveTVGuideFormat.duration(3.5 * 3600), "3h 30m")
        XCTAssertEqual(LiveTVGuideFormat.duration(2 * 3600), "2h")
        XCTAssertEqual(LiveTVGuideFormat.duration(45 * 60), "45m")
        XCTAssertEqual(LiveTVGuideFormat.range(date(6, 0), date(9, 30), calendar: calendar), "06:00 – 09:30")
    }

    func testChannelNames() {
        XCTAssertEqual(LiveTVChannelStyle.displayName("UK: BBC One HD"), "BBC One")
        XCTAssertEqual(LiveTVChannelStyle.displayName("UK | Sky Sports Main Event FHD"), "Sky Sports Main Event")
        XCTAssertEqual(LiveTVChannelStyle.qualityBadge("BBC One HD"), "HD")
        XCTAssertEqual(LiveTVChannelStyle.qualityBadge("Sky Sports UHD"), "4K")
        XCTAssertNil(LiveTVChannelStyle.qualityBadge("Dave"))
    }
}
#endif
