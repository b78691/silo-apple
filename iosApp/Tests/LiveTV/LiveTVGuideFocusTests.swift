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

    func testRightShowsTheNextProgrammeWithALookAhead() {
        // Off the right edge: it comes into view with 20 minutes of what
        // follows, so the selector isn't on the edge and the next press has
        // a programme on screen to go to.
        let target = LiveTVGuideModel.trackScroll(toShow: 1_400, width: 288, scroll: 0, visible: visible,
                                                  fromAnotherRow: false)
        XCTAssertEqual(target, 1_400 + 288 + LiveTVGuideModel.lookAhead - visible, accuracy: 0.5)
    }

    func testAProgrammeCutOffByTheEdgeScrolls() {
        // Moving right fast used to leave the selector half off screen: a
        // programme that fits counted as shown with 360 pt in view.
        let target = LiveTVGuideModel.trackScroll(toShow: 900, width: 576, scroll: 0, visible: visible,
                                                  fromAnotherRow: false)
        XCTAssertEqual(target, 900 + 576 + LiveTVGuideModel.lookAhead - visible, accuracy: 0.5)
        // Going back onto one cut off at the left edge.
        let back = LiveTVGuideModel.trackScroll(toShow: 1_800, width: 576, scroll: 2_000, visible: visible,
                                                fromAnotherRow: false)
        XCTAssertEqual(back, 1_800 - lead, accuracy: 0.5)
    }

    func testASliverFromAnotherRowScrolls() {
        // Up/Down onto a programme with a few points showing at the edge:
        // the track brings it into view instead of leaving focus off screen.
        let target = LiveTVGuideModel.trackScroll(toShow: 1_330, width: 288, scroll: 0, visible: visible,
                                                  fromAnotherRow: true)
        XCTAssertGreaterThan(target, 0)
        // With enough showing, the timeline stays put.
        XCTAssertEqual(LiveTVGuideModel.trackScroll(toShow: 1_000, width: 576, scroll: 0, visible: visible,
                                                    fromAnotherRow: true), 0)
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

    func testNothingIsDrawnLeftOfTheRowsAnchor() {
        // Rows line up by their leftmost child: a programme kept off screen
        // to the left used to push the whole row right of the ruler (an hour
        // and a half on the owner's guide). Off-screen cells now start no
        // further left than the anchor every row and the ruler share.
        let lead = LiveTVEPGGrid.offscreenLead
        // One that starts far off to the left and ends between the anchor
        // and the screen's edge (one ending left of the anchor is never
        // drawn: the row only draws what ends after scroll - 1,200).
        let early = LiveTVGuideLayout.Cell(x: 0, width: 5_000, startsBeforeWindow: false)
        let drawn = LiveTVEPGGrid.onScreen(early, scroll: 6_000, trackWidth: 1_518)
        XCTAssertEqual(drawn.x, 6_000 - lead)
        XCTAssertEqual(drawn.x + drawn.width, 5_000, accuracy: 0.5, "it still ends where it ends")
        let near = LiveTVGuideLayout.Cell(x: 5_500, width: 400, startsBeforeWindow: false)
        XCTAssertEqual(LiveTVEPGGrid.onScreen(near, scroll: 6_000, trackWidth: 1_518).x, 5_500)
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
        XCTAssertEqual(model.scrollX, home + 2 * 264, accuracy: 0.5)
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
