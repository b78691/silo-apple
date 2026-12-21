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

    /// Three channels, each with two ended programmes, one on now that began
    /// 90 minutes before the guide's anchor, and one after it.
    private final class ListSource: LiveTVGuideSource, @unchecked Sendable {
        let accountID = "a"
        let channels: [LiveTVChannel]
        let base: Date
        init(now: Date) {
            base = LiveTVGuideLayout.origin(for: now)
            channels = (1...3).map {
                LiveTVChannel(accountID: "a", streamID: $0, number: $0, name: "Channel \($0)", iconURL: nil,
                              epgChannelID: "ch\($0)", categoryID: "1", hasArchive: false, archiveDays: 0, isAdult: false)
            }
        }
        func times() -> [(TimeInterval, TimeInterval)] {
            [(-240, -180), (-180, -90), (-90, 30), (30, 90)].map { ($0.0 * 60, $0.1 * 60) }
        }
        func categories() async -> [LiveTVGuideCategory] {
            [LiveTVGuideCategory(kind: .all, name: "All", count: 3, isLocked: false)]
        }
        func channels(in category: LiveTVGuideCategory) async -> [LiveTVChannel] { channels }
        func programmes(for channels: [LiveTVChannel], from: Date, to: Date) async -> [String: [LiveTVProgramme]] {
            Dictionary(uniqueKeysWithValues: channels.map { channel in
                (channel.guideKey, times().map {
                    LiveTVProgramme(channelKey: channel.guideKey, start: base.addingTimeInterval($0.0),
                                    stop: base.addingTimeInterval($0.1), title: "P")
                })
            })
        }
        func isFavourite(_ channel: LiveTVChannel) -> Bool { false }
        func setFavourite(_ channel: LiveTVChannel, _ value: Bool) {}
        func lastFormat(of channel: LiveTVChannel) -> (video: String?, audio: String?) { (nil, nil) }
    }

    /// Up/Down flips the highlight of the two rows involved only, and moving
    /// onto a programme already in view doesn't scroll the guide sideways.
    @MainActor
    func testMovingBetweenRowsTouchesOnlyThoseRows() async {
        let now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        let (a, b, c) = (source.channels[0], source.channels[1], source.channels[2])
        XCTAssertEqual(model.programmes(for: b).count, 4)
        XCTAssertTrue(model.isHeroRow(a))
        XCTAssertFalse(model.isHeroRow(b))
        let home = model.scrollX
        let onNow = source.base.addingTimeInterval(-90 * 60)
        model.focusMoved(to: .cell(LiveTVGuideCellID(streamID: b.streamID, start: onNow)))
        XCTAssertFalse(model.isHeroRow(a))
        XCTAssertTrue(model.isHeroRow(b))
        XCTAssertFalse(model.isHeroRow(c))
        XCTAssertEqual(model.scrollX, home, accuracy: 0.5, "the programme on now is in view: no sideways scroll")
    }

    /// Left from the programme on now when the focus engine lands on the
    /// channel column: focus goes to the programme before, not the sidebar.
    @MainActor
    func testLeftIntoThePastGoesToTheProgrammeBefore() async throws {
        let now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        let b = source.channels[1]
        model.focusMoved(to: .cell(LiveTVGuideCellID(streamID: b.streamID, start: source.base.addingTimeInterval(-90 * 60))))
        model.focusMoved(to: .channel(b.streamID))
        XCTAssertEqual(model.mode, .grid)
        try await Task.sleep(nanoseconds: 200_000_000)
        let before = LiveTVGuideCellID(streamID: b.streamID, start: source.base.addingTimeInterval(-180 * 60))
        XCTAssertEqual(model.focusRequest?.target, .cell(before))
        // Half an hour of the programme before that stays in view.
        XCTAssertEqual(model.scrollX,
                       model.layout.x(for: source.base.addingTimeInterval(-180 * 60)) - LiveTVGuideModel.leftLead,
                       accuracy: 0.5)
    }

    /// Back from the grid: focus passing over a programme on its way to the
    /// groups doesn't put the guide back in grid mode (Back was stuck).
    @MainActor
    func testBackToTheGroupsSurvivesFocusPassingOverAProgramme() async {
        var now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        let b = source.channels[1]
        let cell = LiveTVGuideCellID(streamID: b.streamID, start: source.base.addingTimeInterval(-90 * 60))
        model.focusMoved(to: .cell(cell))
        XCTAssertEqual(model.mode, .grid)

        model.showSidebar()
        XCTAssertEqual(model.mode, .sidebar)
        if case .category = model.focusRequest?.target {} else { XCTFail("focus is asked onto the groups") }
        model.focusMoved(to: .cell(cell))
        XCTAssertEqual(model.mode, .sidebar, "the focus engine dropping focus on a programme used to bring the grid back")

        // Once focus is on the groups, Right into a programme enters the grid.
        model.focusMoved(to: .category(model.selectedCategoryID ?? ""))
        model.focusMoved(to: .cell(cell))
        XCTAssertEqual(model.mode, .grid)

        // And if focus never reaches the groups, the hold runs out.
        model.showSidebar()
        now = now.addingTimeInterval(LiveTVGuideModel.sidebarHold + 0.1)
        model.focusMoved(to: .cell(cell))
        XCTAssertEqual(model.mode, .grid)
    }

    /// The track's scroll animates with the sidebar's slide on the move that
    /// brings the grid in, briskly while presses come fast, and otherwise at
    /// the usual pace; a scroll that isn't a focus move (Jump to Now, the
    /// day buttons) never keeps the pace of the one before, and a move that
    /// doesn't scroll leaves the pace alone.
    @MainActor
    func testTheTrackScrollsAtThePaceOfTheMove() async {
        var now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        XCTAssertEqual(model.mode, .sidebar)
        let b = source.channels[1]
        func cell(_ minutes: TimeInterval) -> LiveTVGuideFocus {
            .cell(LiveTVGuideCellID(streamID: b.streamID, start: source.base.addingTimeInterval(minutes * 60)))
        }
        let home = model.scrollX

        // From the groups onto a programme off screen to the left.
        model.focusMoved(to: cell(-240))
        XCTAssertEqual(model.mode, .grid)
        XCTAssertNotEqual(model.scrollX, home, accuracy: 0.5)
        XCTAssertEqual(model.scrollPace, .layout)

        await model.jumpToNow()
        XCTAssertEqual(model.scrollX, home, accuracy: 0.5)
        XCTAssertEqual(model.scrollPace, .normal, "Jump to Now doesn't pan on the sidebar's slide")

        // The next press straight away (the clock hasn't moved): quick.
        model.focusMoved(to: cell(-240))
        XCTAssertEqual(model.scrollPace, .quick)

        // A press after a pause, onto a programme off screen to the right.
        now = now.addingTimeInterval(1)
        model.focusMoved(to: cell(30))
        XCTAssertEqual(model.scrollPace, .normal)

        // A quick press onto a long programme already in view: no scroll, so
        // the pace isn't touched.
        let scroll = model.scrollX
        model.focusMoved(to: cell(-90))
        XCTAssertEqual(model.scrollX, scroll, accuracy: 0.5)
        XCTAssertEqual(model.scrollPace, .normal)
    }

    /// A single press describes the programme in the hero at once; while
    /// presses come fast the hero waits until focus rests, and the
    /// programme with focus (what the buttons act on) is never behind.
    @MainActor
    func testTheHeroWaitsForAQuickRunOfPresses() async throws {
        var now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        let (a, b, c) = (source.channels[0], source.channels[1], source.channels[2])
        XCTAssertEqual(model.shownHero.channel, a)
        func onNow(_ channel: LiveTVChannel) -> LiveTVGuideFocus {
            .cell(LiveTVGuideCellID(streamID: channel.streamID, start: source.base.addingTimeInterval(-90 * 60)))
        }
        model.focusMoved(to: onNow(b))
        XCTAssertEqual(model.shownHero.channel, b, "one press: at once")

        now = now.addingTimeInterval(0.1)
        model.focusMoved(to: onNow(c))
        XCTAssertEqual(model.heroChannel, c)
        XCTAssertEqual(model.shownHero.channel, b, "still moving")
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(model.shownHero.channel, c, "at rest")
        XCTAssertEqual(model.shownHero.programme, model.heroProgramme)
    }

    /// Too far to slide (another day, back to now from yesterday): the track
    /// cross-fades. A move that follows focus never does, whatever its
    /// length: replacing the row would take the focused programme with it.
    @MainActor
    func testOnlyFarJumpsReplaceTheTrack() async {
        let now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        var jumps = model.trackJump
        let b = source.channels[1]
        for minutes in [-240.0, 30, -240] {
            model.focusMoved(to: .cell(LiveTVGuideCellID(streamID: b.streamID,
                                                         start: source.base.addingTimeInterval(minutes * 60))))
        }
        XCTAssertEqual(model.trackJump, jumps, "focus moves slide")

        await model.shiftDay(by: -1)
        XCTAssertGreaterThan(model.trackJump, jumps)
        jumps = model.trackJump
        await model.jumpToNow()
        XCTAssertGreaterThan(model.trackJump, jumps)
        jumps = model.trackJump
        await model.setDay(1)
        XCTAssertGreaterThan(model.trackJump, jumps)
    }

    /// A sideways scroll leaves a programme wholly on screen the same width
    /// at the same place on the timeline, so its cell isn't redrawn.
    func testAScrollLeavesProgrammesOnScreenAsTheyWere() {
        let cell = LiveTVGuideLayout.Cell(x: 25_344.4, width: 387.2, startsBeforeWindow: false)
        let before = LiveTVEPGGrid.onScreen(cell, scroll: 24_816, trackWidth: 1_518)
        let after = LiveTVEPGGrid.onScreen(cell, scroll: 25_080, trackWidth: 1_518)
        XCTAssertEqual(before.x, after.x)
        XCTAssertEqual(before.width, after.width)
    }

    /// A preview stream left behind closes a moment after the guide stops;
    /// the next one still waits the providers' gap after that.
    @MainActor
    func testTheNextPreviewWaitsForTheLastOneToClose() {
        let account = UUID().uuidString
        XCTAssertEqual(LiveTVGuidePreview.startDelay(accountID: account), LiveTVGuidePreview.restDelay)
        XCTAssertGreaterThanOrEqual(LiveTVGuidePreview.startDelay(accountID: account, closing: true),
                                    LiveTVGuidePreview.settle + LiveTVGuidePreview.reopenGap)
    }

    @MainActor
    func testTodayOpensOnNowWithTwoDaysToTheLeft() async {
        let now = self.now
        let model = LiveTVGuideModel(source: EmptySource(), clock: { now })
        let anchor = LiveTVGuideLayout.origin(for: now)
        let day = CGFloat(24 * 60) * model.layout.pointsPerMinute
        XCTAssertEqual(model.anchor, anchor)
        XCTAssertEqual(model.layout.origin, anchor.addingTimeInterval(-2 * 86_400))
        XCTAssertEqual(model.scrollX, model.homeScrollX)
        // Half an hour of the past stays in view left of now.
        XCTAssertEqual(model.homeScrollX, 2 * day - LiveTVGuideModel.leftLead, accuracy: 0.5)
        XCTAssertEqual(model.visibleDate.timeIntervalSince(anchor), 0, accuracy: 1)

        // ‹ goes back a day at a time on Today's timeline, no further than two.
        await model.shiftDay(by: -1)
        XCTAssertEqual(model.dayOffset, 0)
        XCTAssertEqual(model.scrollX, day - LiveTVGuideModel.leftLead, accuracy: 0.5)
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

    /// Back from the player: the selector lands on the programme on now on
    /// the channel last watched, with its row scrolled into view.
    @MainActor
    func testBackFromThePlayerLandsOnTheChannelWatched() async {
        let now = self.now
        let source = ListSource(now: now)
        let model = LiveTVGuideModel(source: source, clock: { now })
        await model.load()
        let c = source.channels[2]
        await model.returnFocus(to: c)
        XCTAssertEqual(model.mode, .grid)
        XCTAssertTrue(model.isHeroRow(c))
        XCTAssertEqual(model.rowScrollRequest?.streamID, c.streamID)
        let onNow = LiveTVGuideCellID(streamID: c.streamID, start: source.base.addingTimeInterval(-90 * 60))
        XCTAssertEqual(model.focusRequest?.target, .cell(onNow))
        XCTAssertEqual(model.scrollX, model.homeScrollX, accuracy: 0.5)

        // A channel from another group (or account) leaves the guide alone.
        let request = model.focusRequest
        let elsewhere = LiveTVChannel(accountID: "a", streamID: 99, number: 99, name: "Elsewhere", iconURL: nil,
                                      epgChannelID: "x99", categoryID: "2", hasArchive: false, archiveDays: 0,
                                      isAdult: false)
        await model.returnFocus(to: elsewhere)
        XCTAssertEqual(model.focusRequest, request)
    }
}
#endif
