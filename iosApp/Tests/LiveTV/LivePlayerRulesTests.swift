#if os(tvOS)
import AetherEngine
import XCTest
@testable import Silo

final class LivePlayerRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_716_800)

    private func channel(archiveDays: Int) -> LiveTVChannel {
        LiveTVChannel(accountID: "a", streamID: 1, number: 101, name: "BBC One HD", iconURL: nil, epgChannelID: "x",
                      categoryID: "1", hasArchive: archiveDays > 0, archiveDays: archiveDays, isAdult: false)
    }

    private func programme(startOffset: TimeInterval, minutes: Double) -> LiveTVProgramme {
        let start = now.addingTimeInterval(startOffset)
        return LiveTVProgramme(channelKey: "x", start: start, stop: start.addingTimeInterval(minutes * 60), title: "P")
    }

    /// An HDR channel is switched once, by the engine (range and rate
    /// together); the player's own SDR rate request is only for SDR pictures.
    func testOnlySDRPicturesGetThePlayersRateRequest() {
        XCTAssertTrue(LivePlayerModel.playerMatchesRate(source: .sdr, hdrAllowed: true))
        for hdr in [VideoFormat.hdr10, .hdr10Plus, .hlg, .dolbyVision] {
            XCTAssertFalse(LivePlayerModel.playerMatchesRate(source: hdr, hdrAllowed: true), "\(hdr)")
            XCTAssertTrue(LivePlayerModel.playerMatchesRate(source: hdr, hdrAllowed: false), "\(hdr)")
        }
    }

    /// MPEG-TS has its rate written by the engine before the picture: the
    /// player writes none on top (a second switch froze the picture).
    func testOnlyHLSGetsThePlayersRateRequest() {
        XCTAssertTrue(LivePlayerModel.playerWritesRate(format: .hls))
        XCTAssertFalse(LivePlayerModel.playerWritesRate(format: .mpegTS))
    }

    /// A live channel that stalls plays on once a start's worth of video is
    /// buffered again, not when AVPlayer's own estimate says so (which left
    /// a channel frozen under "Buffering…" for seconds just after it began).
    func testAStalledLiveChannelResumesOnAShortBuffer() {
        XCTAssertEqual(LivePlayerModel.rebufferResumeSeconds(isLive: true, buffer: .normal), 1.5)
        XCTAssertEqual(LivePlayerModel.rebufferResumeSeconds(isLive: true, buffer: .zero), 1.0)
        XCTAssertEqual(LivePlayerModel.rebufferResumeSeconds(isLive: true, buffer: .large), 3.0)
        XCTAssertNil(LivePlayerModel.rebufferResumeSeconds(isLive: false, buffer: .normal), "catch-up is AVPlayer's call")
    }

    func testWatchLiveIsALiveLoad() {
        let p = programme(startOffset: -600, minutes: 60)
        let r = LiveTVPlaybackRequest.make(channel: channel(archiveDays: 7), programme: p, fromStart: false, lineup: [], now: now)
        XCTAssertEqual(r.mode, .live)
    }

    func testStartOverUsesCatchUpOnlyOnArchiveChannels() {
        let p = programme(startOffset: -600, minutes: 60)
        let archived = LiveTVPlaybackRequest.make(channel: channel(archiveDays: 7), programme: p, fromStart: true,
                                                  lineup: [], now: now)
        XCTAssertEqual(archived.mode, .catchUp(p))
        let plain = LiveTVPlaybackRequest.make(channel: channel(archiveDays: 0), programme: p, fromStart: true,
                                               lineup: [], now: now)
        XCTAssertEqual(plain.mode, .live)
    }

    func testCatchUpRespectsTheArchiveWindow() {
        let old = programme(startOffset: -3 * 86_400, minutes: 60)
        // Outside the archive: the channel plays live instead.
        XCTAssertEqual(LiveTVPlaybackRequest.make(channel: channel(archiveDays: 2), programme: old, fromStart: true,
                                                  lineup: [], now: now).mode, .live)
        XCTAssertEqual(LiveTVPlaybackRequest.make(channel: channel(archiveDays: 7), programme: old, fromStart: true,
                                                  lineup: [], now: now).mode, .catchUp(old))
    }

    func testAnEndedProgrammeCellPlaysFromTheArchiveOrLive() {
        let ended = programme(startOffset: -7200, minutes: 60)
        XCTAssertEqual(LiveTVPlaybackRequest.make(channel: channel(archiveDays: 7), programme: ended, fromStart: false,
                                                  lineup: [], now: now).mode, .catchUp(ended))
        XCTAssertEqual(LiveTVPlaybackRequest.make(channel: channel(archiveDays: 0), programme: ended, fromStart: false,
                                                  lineup: [], now: now).mode, .live)
    }

    func testUpcomingProgrammesPlayTheChannelLive() {
        let next = programme(startOffset: 1800, minutes: 30)
        XCTAssertEqual(LiveTVPlaybackRequest.make(channel: channel(archiveDays: 7), programme: next, fromStart: true,
                                                  lineup: [], now: now).mode, .live)
        XCTAssertFalse(LiveTVPlaybackRequest.catchUpAvailable(channel: channel(archiveDays: 7), programme: next, now: now))
    }

    @MainActor
    func testDemoClockMapsBehindLiveOntoTheProgramme() {
        let p = programme(startOffset: -80 * 60, minutes: 195)
        let model = LivePlayerModel(
            request: LiveTVPlaybackRequest(channel: channel(archiveDays: 7), lineup: [], mode: .live),
            engine: nil, guide: nil, clock: { self.now }
        )
        model.setDemoState(behind: 0, programme: p, upNext: nil, samples: [])
        XCTAssertTrue(model.isAtLiveEdge)
        XCTAssertFalse(model.canSkipForward)
        model.setDemoState(behind: 2400, programme: p, upNext: nil, samples: [])
        XCTAssertFalse(model.isAtLiveEdge)
        XCTAssertTrue(model.canSkipForward)
        XCTAssertEqual(model.playheadTime, now.addingTimeInterval(-2400))
        XCTAssertEqual(LivePlayerView.mmss(2400), "40:00")
    }

    /// "This channel keeps buffering" goes by itself after a minute of
    /// steady playing; a new rebuffer restarts that minute.
    @MainActor
    func testTheBufferingWarningGoesByItselfOnceSmooth() {
        var time = now
        let model = LivePlayerModel(
            request: LiveTVPlaybackRequest(channel: channel(archiveDays: 0), lineup: [], mode: .live),
            engine: nil, guide: nil, clock: { time }
        )
        model.setDemoState(behind: 0, programme: nil, upNext: nil, samples: [])
        for _ in 0..<LivePlayerModel.healthRebuffers { model.noteRebufferForTesting() }
        XCTAssertTrue(model.healthWarning)
        time = now.addingTimeInterval(30)
        model.clearHealthWarningIfSettled()
        XCTAssertTrue(model.healthWarning)
        model.noteRebufferForTesting()
        time = now.addingTimeInterval(80)
        model.clearHealthWarningIfSettled()
        XCTAssertTrue(model.healthWarning, "a rebuffer at 30 s restarts the minute")
        time = now.addingTimeInterval(91)
        model.clearHealthWarningIfSettled()
        XCTAssertFalse(model.healthWarning)
    }

    /// A resting thumb wobbles; only real travel is a swipe.
    func testAThumbWobbleIsStillARest() {
        let start = CGPoint(x: 960, y: 540)
        XCTAssertFalse(LiveTVRestingTouchRecognizer.isSwipe(from: start, to: CGPoint(x: 1_020, y: 580)))
        XCTAssertFalse(LiveTVRestingTouchRecognizer.isSwipe(from: start, to: CGPoint(x: 960, y: 670)))
        XCTAssertTrue(LiveTVRestingTouchRecognizer.isSwipe(from: start, to: CGPoint(x: 960, y: 760)))
    }

    /// The guide preview never asks the TV for another frame rate or
    /// dynamic range (the full-screen player still does).
    func testTheGuidePreviewNeverSwitchesTheTV() {
        let players = LoadOptions(httpHeaders: ["User-Agent": "Silo"], matchContentEnabled: true, panelIsInHDRMode: true,
                                  isLive: true, dvrWindowSeconds: 1800)
        let options = LiveTVOpenStream.quiet(players)
        XCTAssertEqual(options.displayCriteriaOwner, .host)
        XCTAssertFalse(options.matchContentEnabled)
        XCTAssertFalse(options.panelIsInHDRMode)
        XCTAssertFalse(options.attemptsHDRMasterOnUnprovenPanel)
        // The rest stays the player's, which may take the stream over.
        XCTAssertTrue(options.isLive)
        XCTAssertEqual(options.dvrWindowSeconds, 1800)
        XCTAssertEqual(options.httpHeaders["User-Agent"], "Silo")
    }

    /// A stream opened quietly is taken over unless the TV would show it
    /// better from a start of its own (HDR), or its rate isn't known yet.
    func testWhichStreamsThePlayerTakesOver() {
        func can(_ source: VideoFormat, _ rate: Double?, matches: Bool = true, hdr: Bool = true) -> Bool {
            LiveTVOpenStream.canTakeOver(source: source, rate: rate, matchesRate: matches, hdrAllowed: hdr)
        }
        XCTAssertTrue(can(.sdr, 50))
        XCTAssertFalse(can(.hdr10, 50))
        XCTAssertFalse(can(.dolbyVision, 25))
        XCTAssertTrue(can(.hdr10, 50, hdr: false), "HDR off in Silo: it plays tone-mapped either way")
        XCTAssertFalse(can(.sdr, nil), "the TV has to be asked for its rate")
        XCTAssertTrue(can(.sdr, nil, matches: false))
    }

    /// Pressing Up again and again doesn't open every channel passed over;
    /// a single change opens at once.
    func testOnlyARunOfZapsWaits() {
        XCTAssertEqual(LivePlayerModel.openDelay(sinceLastLoad: nil, isReconnect: false), 0)
        XCTAssertEqual(LivePlayerModel.openDelay(sinceLastLoad: 5, isReconnect: false), 0)
        XCTAssertGreaterThan(LivePlayerModel.openDelay(sinceLastLoad: 0.3, isReconnect: false), 0)
        XCTAssertEqual(LivePlayerModel.openDelay(sinceLastLoad: 0.3, isReconnect: true), 0)
    }
}
#endif
