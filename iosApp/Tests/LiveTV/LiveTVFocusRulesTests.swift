#if os(tvOS)
import XCTest
@testable import Silo

/// Focus that has to land (the player's controls, Back to the groups), and
/// guide cells that look the same wherever they sit on the timeline.
@MainActor
final class LiveTVFocusRulesTests: XCTestCase {
    func testPlayerFocusSettlesOnAnyControlOnceTheControlsShow() {
        typealias C = LivePlayerView.Control
        // Showing the controls: nowhere, or still the catcher, isn't settled.
        XCTAssertFalse(LivePlayerView.focusSettled(nil, target: .playPause))
        XCTAssertFalse(LivePlayerView.focusSettled(C.catcher, target: .playPause))
        // Any control is (the user may already have moved on from Play/Pause).
        XCTAssertTrue(LivePlayerView.focusSettled(C.playPause, target: .playPause))
        XCTAssertTrue(LivePlayerView.focusSettled(C.guide, target: .playPause))
        // Hiding them: only the catcher is.
        XCTAssertTrue(LivePlayerView.focusSettled(C.catcher, target: .catcher))
        XCTAssertFalse(LivePlayerView.focusSettled(C.playPause, target: .catcher))
        XCTAssertFalse(LivePlayerView.focusSettled(nil, target: .catcher))
        // The buffering notice's fixes: focus has to reach that very button.
        XCTAssertFalse(LivePlayerView.focusSettled(C.playPause, target: .healthFormat))
        XCTAssertTrue(LivePlayerView.focusSettled(C.healthFormat, target: .healthFormat))
        // A backup channel is offered: focus goes up to it from Play/Pause.
        XCTAssertFalse(LivePlayerView.focusSettled(C.playPause, target: .problemBackup(0)))
        XCTAssertTrue(LivePlayerView.focusSettled(C.problemBackup(0), target: .problemBackup(0)))
        // Retries stop within about a second and a half.
        XCTAssertLessThanOrEqual(LivePlayerView.focusRetries.reduce(0, +), 1_500)
    }

    func testGuideFocusMovesSettleOnTheSameKindOfItem() {
        let cell = LiveTVGuideFocus.cell(LiveTVGuideCellID(streamID: 1, start: Date(timeIntervalSince1970: 0)))
        XCTAssertTrue(IPTVGuideView.sameKind(.category("a"), .category("b")))
        XCTAssertFalse(IPTVGuideView.sameKind(cell, .category("a")))
        XCTAssertTrue(IPTVGuideView.sameKind(cell, .cell(LiveTVGuideCellID(streamID: 2, start: .now))))
        XCTAssertTrue(IPTVGuideView.isCategory(.category("a")))
        XCTAssertFalse(IPTVGuideView.isCategory(cell))
        XCTAssertFalse(IPTVGuideView.isCategory(nil))
    }

    func testProgrammeTintIsTheSameBeforeDuringAndAfterAiring() {
        let theme = LiveTVTheme(settings: nil)
        theme.genreColours = .tint
        let past = theme.genreFill(.sports, status: .past)
        XCTAssertNotNil(past)
        XCTAssertEqual(past, theme.genreFill(.sports, status: .live))
        XCTAssertEqual(past, theme.genreFill(.sports, status: .upcoming))
    }
}
#endif
