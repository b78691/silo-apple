#if os(tvOS)
import XCTest
@testable import Silo

/// The guide's timeline stays put while focus moves: Up/Down never slides
/// it, Left/Right only as far as needed, cells are focusable by the part on
/// screen, and a guide left alone keeps now in view.
final class LiveTVGuideFocusTests: XCTestCase {
    private let visible: CGFloat = 1338
    private let lead = LiveTVGuideModel.leftLead

    func testUpDownNeverSlidesTheTimelineWhileTheProgrammeShows() {
        // A programme on now that began four hours ago: only its end shows.
        let scroll: CGFloat = 10_000
        let target = LiveTVGuideModel.trackScroll(toShow: scroll - 2_300, width: 2_600, scroll: scroll, visible: visible,
                                                  fromAnotherRow: true)
        XCTAssertEqual(target, scroll, "it used to scroll to the programme's start, throwing now to the far right")
    }

    func testAProgrammeAlreadyReadableDoesNotScroll() {
        XCTAssertEqual(LiveTVGuideModel.trackScroll(toShow: 500, width: 600, scroll: 0, visible: visible,
                                                    fromAnotherRow: false), 0)
        // A long one that began off screen, with plenty showing: stays.
        XCTAssertEqual(LiveTVGuideModel.trackScroll(toShow: -800, width: 1_400, scroll: 0, visible: visible,
                                                    fromAnotherRow: false), 0)
    }

    func testRightScrollsJustEnoughToShowTheNextProgramme() {
        // Off the right edge: its end comes to the edge, no further.
        let target = LiveTVGuideModel.trackScroll(toShow: 1_400, width: 288, scroll: 0, visible: visible,
                                                  fromAnotherRow: false)
        XCTAssertEqual(target, 1_400 + 288 - visible, accuracy: 0.5)
    }

    func testLeftKeepsHalfAnHourBeforeTheProgramme() {
        let target = LiveTVGuideModel.trackScroll(toShow: 2_000, width: 576, scroll: 2_700, visible: visible,
                                                  fromAnotherRow: false)
        XCTAssertEqual(target, 2_000 - lead, accuracy: 0.5)
    }

    func testCellsOfferOnlyTheirOnScreenPartToFocus() {
        let long = LiveTVGuideLayout.Cell(x: 100, width: 5_000, startsBeforeWindow: false)
        let shown = LiveTVEPGGrid.onScreen(long, scroll: 1_000, trackWidth: 1_518)
        XCTAssertEqual(shown.x, 1_000)
        XCTAssertEqual(shown.width, 1_518, accuracy: 0.5)
        // Wholly off screen: kept where it is, so Left/Right can reach it.
        let next = LiveTVGuideLayout.Cell(x: 2_600, width: 300, startsBeforeWindow: false)
        let away = LiveTVEPGGrid.onScreen(next, scroll: 1_000, trackWidth: 1_518)
        XCTAssertEqual(away.x, 2_600)
        XCTAssertEqual(away.width, 300)
    }

    private final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private final class EmptySource: LiveTVGuideSource, @unchecked Sendable {
        let accountID = "a"
        func categories() async -> [LiveTVGuideCategory] { [] }
        func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel] { [] }
        func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] { [:] }
        func isFavourite(_ channel: LiveTVChannel) -> Bool { false }
        func setFavourite(_ channel: LiveTVChannel, _ value: Bool) {}
        func lastFormat(of channel: LiveTVChannel) -> (video: String?, audio: String?) { (nil, nil) }
    }

    @MainActor
    func testAGuideLeftAloneFollowsTheClock() {
        let clock = Clock(Date(timeIntervalSince1970: 1_796_717_700))
        let model = LiveTVGuideModel(source: EmptySource(), clock: { clock.now })
        let home = model.scrollX
        // An hour later, nobody has touched it: now is still half an hour in.
        clock.now = clock.now.addingTimeInterval(3_600)
        model.tick()
        XCTAssertEqual(model.scrollX, home + 2 * 288, accuracy: 0.5)
        XCTAssertEqual(model.scrollX, model.homeScrollX, accuracy: 0.5)
    }

    @MainActor
    func testAGuideScrolledIntoTheFutureIsLeftThere() {
        let clock = Clock(Date(timeIntervalSince1970: 1_796_717_700))
        let model = LiveTVGuideModel(source: EmptySource(), clock: { clock.now })
        model.scrollX += 3_000
        let browsing = model.scrollX
        clock.now = clock.now.addingTimeInterval(3_600)
        model.tick()
        XCTAssertEqual(model.scrollX, browsing, accuracy: 0.5)
    }
}
#endif
