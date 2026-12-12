#if os(tvOS)
import XCTest
@testable import Silo

/// The on-device network log: what it writes down (never a login, key,
/// provider address or query), and that it stays small and short-lived.
final class LiveTVNetworkLogTests: XCTestCase {
    private let provider: Set<String> = ["line.provider.test"]

    private func describe(_ text: String, image: Bool = false) -> (service: String, endpoint: String) {
        LiveTVNetworkLog.describe(URL(string: text)!, providerHosts: provider, isImage: image)
    }

    func testProviderCallsKeepNoLogin() {
        let api = describe("http://line.provider.test:8080/player_api.php?username=alice&password=secret&action=get_live_streams")
        XCTAssertEqual(api.service, "Provider")
        XCTAssertEqual(api.endpoint, "get_live_streams")
        XCTAssertEqual(describe("http://line.provider.test:8080/player_api.php?username=alice&password=secret").endpoint,
                       "account info")
        XCTAssertEqual(describe("http://line.provider.test:8080/xmltv.php?username=alice&password=secret").endpoint, "xmltv")
        XCTAssertEqual(describe("http://line.provider.test:8080/live/alice/secret/1234.ts").endpoint, "live stream")
        XCTAssertEqual(describe("http://line.provider.test:8080/timeshift/alice/secret/60/2026-12-12:20-00/1234.ts").endpoint,
                       "catch-up")
        XCTAssertEqual(describe("http://line.provider.test:8080/player_api.php?action=get_vod_streams").endpoint, "other action")
    }

    func testSportsKeysAreRedacted() {
        let db = describe("https://www.thesportsdb.com/api/v1/json/MyPremiumKey123/eventsday.php?d=2026-12-12&l=4328")
        XCTAssertEqual(db.service, "TheSportsDB")
        XCTAssertEqual(db.endpoint, "/api/v1/json/<key>/eventsday.php")
        let espn = describe("https://site.api.espn.com/apis/site/v2/sports/soccer/eng.1/scoreboard?dates=20261212")
        XCTAssertEqual(espn.service, "ESPN")
        XCTAssertEqual(espn.endpoint, "/apis/site/v2/sports/soccer/eng.1/scoreboard")
        XCTAssertEqual(describe("https://v3.football.api-sports.io/fixtures/statistics?fixture=1").endpoint, "/fixtures/statistics")
        XCTAssertEqual(LiveTVNetworkLog.redacted("/a/9f8e7d6c5b4a39281706f5e4d3c2b1a0/b"), "/a/<redacted>/b")
    }

    func testLogosAndUnknownHosts() {
        XCTAssertEqual(describe("http://line.provider.test/logos/bbc.png", image: true).endpoint, "provider logo")
        XCTAssertEqual(describe("https://a.espncdn.com/i/teamlogos/soccer/500/1.png", image: true).service, "ESPN images")
        let other = describe("https://tracker.example.org/collect?id=1")
        XCTAssertEqual(other.service, "Other")
        XCTAssertEqual(other.endpoint, "tracker.example.org", "only the host, never the path or query")
    }

    func testEntriesDeleteThemselvesAfterADay() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("netlog-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let log = LiveTVNetworkLog(fileURL: file)
        let now = Date()
        func entry(_ age: TimeInterval) -> LiveTVNetworkEntry {
            LiveTVNetworkEntry(date: now.addingTimeInterval(-age), service: "ESPN", endpoint: "/x", status: 200,
                               bytes: 10, ms: 5, context: "tab", unattended: false)
        }
        log.append(entry(25 * 3600))
        log.append(entry(3600))
        XCTAssertEqual(log.all(now: now).count, 1, "a day-old entry is gone")
        XCTAssertEqual(log.all(now: now.addingTimeInterval(24 * 3600)).count, 0)

        // A fresh log reads the file back without the expired entries.
        log.append(entry(60))
        log.clear()
        XCTAssertEqual(LiveTVNetworkLog(fileURL: file).all(now: now).count, 0)
    }

    func testTheLogStaysSmall() {
        let log = LiveTVNetworkLog(fileURL: nil)
        let now = Date()
        for i in 0..<(LiveTVNetworkLog.capacity + 50) {
            log.append(LiveTVNetworkEntry(date: now.addingTimeInterval(Double(i) * 0.001), service: "ESPN", endpoint: "/x",
                                          status: 200, bytes: 1, ms: 1, context: "tab", unattended: false))
        }
        XCTAssertEqual(log.all(now: now).count, LiveTVNetworkLog.capacity)
    }

    func testActivityFlagsRequestsOutsideLiveTV() {
        let activity = LiveTVActivity.shared
        let before = activity.snapshot()
        activity.enter(.player)
        XCTAssertTrue(activity.snapshot().screens.contains(.player))
        activity.leave(.player)
        XCTAssertEqual(activity.snapshot().screens, before.screens)
        XCTAssertTrue(LiveTVActivity.Snapshot(screens: [], appActive: true).isUnattended)
        XCTAssertTrue(LiveTVActivity.Snapshot(screens: [.tab], appActive: false).isUnattended)
        XCTAssertFalse(LiveTVActivity.Snapshot(screens: [.tab], appActive: true).isUnattended)
    }
}
#endif
