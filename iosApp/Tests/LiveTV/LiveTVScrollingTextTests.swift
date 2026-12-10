#if os(tvOS)
import XCTest
@testable import Silo

/// "Scroll long channel names": on by default, saved under a `livetv.` key,
/// and the pass rests, runs through, and comes round to where it began.
final class LiveTVScrollingTextTests: XCTestCase {
    private var suite = ""

    override func tearDown() {
        if !suite.isEmpty { UserDefaults().removePersistentDomain(forName: suite) }
    }

    func testOnByDefaultAndRemembered() {
        suite = "org.silo.livetv.test.\(UUID().uuidString)"
        let settings = LiveTVSettings(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertTrue(settings.scrollingChannelNames)
        settings.scrollingChannelNames = false
        XCTAssertFalse(LiveTVSettings(defaults: UserDefaults(suiteName: suite)!).scrollingChannelNames)
        XCTAssertNotNil(settings.defaults.object(forKey: "livetv.scrollingChannelNames"))
    }

    func testScrollRestsThenRunsThenLoops() {
        let width: CGFloat = 300
        XCTAssertEqual(LiveTVScrollingText.offset(at: 0, width: width), 0)
        XCTAssertEqual(LiveTVScrollingText.offset(at: LiveTVScrollingText.pause - 0.1, width: width), 0, "rests first")
        let oneSecondIn = LiveTVScrollingText.offset(at: LiveTVScrollingText.pause + 1, width: width)
        XCTAssertEqual(oneSecondIn, -LiveTVScrollingText.speed, accuracy: 0.01)
        let cycle = LiveTVScrollingText.pause + Double((width + LiveTVScrollingText.gap) / LiveTVScrollingText.speed)
        XCTAssertEqual(LiveTVScrollingText.offset(at: cycle + 0.1, width: width), 0, "a new pass starts at rest")
    }
}
#endif
