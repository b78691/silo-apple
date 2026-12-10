#if os(tvOS)
import XCTest
@testable import Silo

/// Why a channel or replay didn't play, and whose side it's on: what the
/// stream sent, what the provider answered, and which explanation wins.
final class LivePlaybackProblemTests: XCTestCase {
    func testClassifiesWhatTheStreamSent() {
        var ts = Data([0x47, 0x40, 0x00, 0x10])
        ts.append(Data(repeating: 0xFF, count: 200))
        XCTAssertEqual(LivePlaybackDiagnosis.classify(status: 200, body: ts), .video)
        XCTAssertEqual(LivePlaybackDiagnosis.classify(status: 200, body: Data("#EXTM3U\n#EXT-X-VERSION:3".utf8)), .video)
        XCTAssertEqual(LivePlaybackDiagnosis.classify(status: 200, body: Data()), .empty)
        XCTAssertEqual(LivePlaybackDiagnosis.classify(status: 404, body: Data("nope".utf8)), .status(404))
        XCTAssertEqual(
            LivePlaybackDiagnosis.classify(status: 200, body: Data("<html><body><h1>Max connections reached</h1></body></html>".utf8)),
            .text("Max connections reached"),
            "a panel's notice is shown in its own words, without markup"
        )
    }

    func testProviderAnswersMapToProblems() {
        XCTAssertEqual(LivePlaybackDiagnosis.fromStatus(403), .refused(status: 403))
        XCTAssertEqual(LivePlaybackDiagnosis.fromStatus(404), .notFound)
        XCTAssertEqual(LivePlaybackDiagnosis.fromStatus(509), .rateLimited)
        XCTAssertEqual(LivePlaybackDiagnosis.fromStatus(502), .providerError(status: 502))
        XCTAssertNil(LivePlaybackDiagnosis.fromStatus(200))
        XCTAssertEqual(LivePlaybackDiagnosis.accountKind(status: "Expired"), .accountExpired)
        XCTAssertEqual(LivePlaybackDiagnosis.accountKind(status: "Banned"), .accountDisabled)
        XCTAssertEqual(LivePlaybackDiagnosis.accountKind(status: nil), .loginRejected)
    }

    func testVideoArrivingMeansTheAppIsAtFault() {
        let kind = LivePlaybackDiagnosis.verdict(account: .fine, engine: nil, probe: .video, engineMessage: "decoder")
        XCTAssertEqual(kind, .playerFailed(detail: "decoder"))
        XCTAssertEqual(LivePlaybackProblem(kind: kind, isCatchUp: true).side, .app)
    }

    func testAClosedAccountExplainsEverything() {
        let kind = LivePlaybackDiagnosis.verdict(account: .problem(.accountExpired), engine: .notFound, probe: nil,
                                                 engineMessage: nil)
        XCTAssertEqual(kind, .accountExpired)
        XCTAssertFalse(LivePlaybackProblem(kind: kind, isCatchUp: false).isRetryable)
    }

    func testAFullAccountExplainsOnlyARefusal() {
        // The provider may still count the stream just closed.
        XCTAssertEqual(LivePlaybackDiagnosis.verdict(account: .limit(max: 1), engine: .refused(status: 403), probe: nil,
                                                     engineMessage: nil), .connectionLimit(max: 1))
        XCTAssertEqual(LivePlaybackDiagnosis.verdict(account: .limit(max: 1), engine: nil, probe: .video,
                                                     engineMessage: nil), .playerFailed(detail: nil))
    }

    func testNoAnswerAnywhereIsTheConnection() {
        let kind = LivePlaybackDiagnosis.verdict(account: .unreachable, engine: nil, probe: .empty, engineMessage: nil)
        XCTAssertEqual(kind, .unreachable)
        XCTAssertEqual(LivePlaybackProblem(kind: kind, isCatchUp: false).side, .network)
    }

    func testCatchUpWordingSaysArchive() {
        let replay = LivePlaybackProblem(kind: .notFound, isCatchUp: true)
        XCTAssertEqual(replay.side, .provider)
        XCTAssertTrue(replay.title.contains("archive"))
        XCTAssertFalse(LivePlaybackProblem(kind: .notFound, isCatchUp: false).title.contains("archive"))
    }

    func testCatchUpCanAskForTheHLSArchive() {
        let credentials = XtreamCredentials(server: "http://example.test:8080", username: "u", password: "p")!
        let url = XtreamEndpoint.timeshift(streamID: 7, start: Date(timeIntervalSince1970: 1_796_716_800), durationMinutes: 45,
                                           serverTimeZone: TimeZone(identifier: "UTC")!, format: .hls).url(for: credentials)
        XCTAssertTrue(url.path.hasPrefix("/timeshift/u/p/45/"))
        XCTAssertTrue(url.path.hasSuffix("/7.m3u8"))
    }
}
#endif
