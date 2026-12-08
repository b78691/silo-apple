#if os(tvOS)
import XCTest
@testable import Silo

final class XtreamEndpointTests: XCTestCase {
    private let credentials = XtreamCredentials(
        server: "http://line.provider.tv:8080/some/path?x=1", username: "silo user", password: "p@ss+w/rd#1"
    )!

    /// One value of every case. The switch has no default, so adding a case
    /// to `XtreamEndpoint` fails to compile here until it is reviewed and
    /// covered by the no-VOD test below.
    private func everyEndpoint() -> [XtreamEndpoint] {
        let samples: [XtreamEndpoint] = [
            .accountInfo, .liveCategories, .liveStreams(categoryID: nil), .liveStreams(categoryID: "12"),
            .shortEPG(streamID: 1, limit: nil), .shortEPG(streamID: 1, limit: 4), .simpleDataTable(streamID: 1),
            .xmltv, .liveStream(streamID: 1, format: .hls), .liveStream(streamID: 1, format: .mpegTS),
            .timeshift(streamID: 1, start: Date(timeIntervalSince1970: 1_796_716_800), durationMinutes: 60,
                       serverTimeZone: TimeZone(identifier: "Europe/London")!),
        ]
        for endpoint in samples {
            switch endpoint {
            case .accountInfo, .liveCategories, .liveStreams, .shortEPG, .simpleDataTable, .xmltv, .liveStream,
                 .timeshift:
                break
            }
        }
        return samples
    }

    func testNoVODCanBeExpressed() {
        let forbiddenActions = ["get_vod_categories", "get_vod_streams", "get_vod_info", "get_series",
                                "get_series_categories", "get_series_info"]
        for endpoint in everyEndpoint() {
            let url = endpoint.url(for: credentials)
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            let lowered = url.absoluteString.lowercased()
            XCTAssertFalse(lowered.contains("/movie/"), "\(endpoint)")
            XCTAssertFalse(lowered.contains("/series/"), "\(endpoint)")
            XCTAssertFalse(lowered.contains("get_vod"), "\(endpoint)")
            XCTAssertFalse(lowered.contains("get_series"), "\(endpoint)")
            for action in forbiddenActions { XCTAssertFalse(lowered.contains(action)) }

            let allowedPaths = ["/player_api.php", "/xmltv.php"]
            let path = components.percentEncodedPath
            XCTAssertTrue(
                allowedPaths.contains(path) || path.hasPrefix("/live/") || path.hasPrefix("/timeshift/"),
                "unexpected path \(path)"
            )
            if let action = components.queryItems?.first(where: { $0.name == "action" })?.value {
                XCTAssertTrue(XtreamEndpoint.allowedActions.contains(action), "unexpected action \(action)")
            }
        }
        XCTAssertTrue(XtreamEndpoint.allowedActions.allSatisfy { !$0.contains("vod") && !$0.contains("series") })
    }

    func testServerIsReducedToSchemeHostAndPort() {
        XCTAssertEqual(credentials.server.absoluteString, "http://line.provider.tv:8080")
        XCTAssertEqual(XtreamCredentials(server: "line.provider.tv", username: "u", password: "p")?.server.absoluteString,
                       "http://line.provider.tv")
        XCTAssertNil(XtreamCredentials(server: "ftp://x", username: "u", password: "p"))
        XCTAssertNil(XtreamCredentials(server: "http://x", username: "", password: "p"))
    }

    func testAPIURLs() {
        let info = XtreamEndpoint.accountInfo.url(for: credentials)
        let items = URLComponents(url: info, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "username" }?.value, "silo user")
        XCTAssertEqual(items.first { $0.name == "password" }?.value, "p@ss+w/rd#1")
        XCTAssertNil(items.first { $0.name == "action" })
        XCTAssertTrue(info.absoluteString.contains("p@ss%2Bw/rd%231") || info.absoluteString.contains("p%40ss%2Bw%2Frd%231"),
                      info.absoluteString)

        let streams = XtreamEndpoint.liveStreams(categoryID: nil).url(for: credentials)
        XCTAssertTrue(streams.absoluteString.contains("action=get_live_streams"))
        XCTAssertFalse(streams.absoluteString.contains("category_id"))

        let short = XtreamEndpoint.shortEPG(streamID: 42, limit: nil).url(for: credentials)
        XCTAssertTrue(short.absoluteString.contains("action=get_short_epg"))
        XCTAssertTrue(short.absoluteString.contains("stream_id=42"))

        XCTAssertEqual(XtreamEndpoint.xmltv.url(for: credentials).path, "/xmltv.php")
    }

    func testStreamURLs() {
        let live = XtreamEndpoint.liveStream(streamID: 10042, format: .hls).url(for: credentials)
        XCTAssertEqual(live.absoluteString, "http://line.provider.tv:8080/live/silo%20user/p@ss%2Bw%2Frd%231/10042.m3u8")
        let ts = XtreamEndpoint.liveStream(streamID: 7, format: .mpegTS).url(for: credentials)
        XCTAssertTrue(ts.absoluteString.hasSuffix("/7.ts"))
    }

    func testTimeshiftUsesTheProviderTimeZone() {
        // 2026-12-08 08:00 UTC. London is on GMT in December, New York 5 h behind.
        let start = Date(timeIntervalSince1970: 1_796_716_800)
        XCTAssertEqual(XtreamEndpoint.timeshiftStamp(start, in: TimeZone(identifier: "Europe/London")!), "2026-12-08:08-00")
        XCTAssertEqual(XtreamEndpoint.timeshiftStamp(start, in: TimeZone(identifier: "America/New_York")!), "2026-12-08:03-00")
        let url = XtreamEndpoint.timeshift(streamID: 5, start: start, durationMinutes: 90,
                                           serverTimeZone: TimeZone(identifier: "Europe/Berlin")!).url(for: credentials)
        XCTAssertTrue(url.absoluteString.hasSuffix("/timeshift/silo%20user/p@ss%2Bw%2Frd%231/90/2026-12-08:09-00/5.ts"),
                      url.absoluteString)
    }

    func testLogNamesNeverContainCredentials() {
        for endpoint in everyEndpoint() {
            XCTAssertFalse(endpoint.logName.contains("silo"))
            XCTAssertFalse(endpoint.logName.contains("p@ss"))
        }
    }
}
#endif
