#if os(tvOS)
import XCTest
@testable import Silo

final class XtreamDecodingTests: XCTestCase {
    func testAccountInfoWithStringNumbers() throws {
        let info = try JSONDecoder().decode(XtreamAccountInfo.self, from: LiveTVFixtures.accountInfo(
            now: Date(timeIntervalSince1970: 1_796_716_800), maxConnections: 2
        ))
        XCTAssertTrue(info.isAuthenticated)
        XCTAssertEqual(info.userInfo.status, "Active")
        XCTAssertEqual(info.userInfo.maxConnections, 2)
        XCTAssertEqual(info.userInfo.activeConnections, 1)
        XCTAssertFalse(info.userInfo.isTrial)
        XCTAssertEqual(info.userInfo.expiresAt, Date(timeIntervalSince1970: 1_804_982_400))
        XCTAssertEqual(info.serverTimeZone.identifier, "Europe/London")
        XCTAssertEqual(info.serverInfo.timestampNow, Date(timeIntervalSince1970: 1_796_716_800))
    }

    func testRejectedLogin() throws {
        let data = Data(#"{"user_info":{"auth":0}}"#.utf8)
        let info = try JSONDecoder().decode(XtreamAccountInfo.self, from: data)
        XCTAssertFalse(info.isAuthenticated)
        let expired = Data(#"{"user_info":{"auth":1,"status":"Expired","exp_date":null,"max_connections":1}}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(XtreamAccountInfo.self, from: expired).isAuthenticated)
    }

    func testLiveStreamsWithMixedTypesAndNulls() throws {
        let data = Data("""
        [{"num":101,"name":" BBC One HD ","stream_id":"10042","stream_icon":"","epg_channel_id":"bbcone.uk",
          "category_id":3,"tv_archive":1,"tv_archive_duration":"7","is_adult":"0"},
         {"num":"102","name":"ITV1","stream_id":10043,"stream_icon":null,"epg_channel_id":null,"category_id":"3",
          "tv_archive":0,"tv_archive_duration":0,"is_adult":0},
         {"num":103,"name":"No id","stream_id":null}]
        """.utf8)
        let streams = try JSONDecoder().decode([XtreamLossyElement<XtreamLiveStream>].self, from: data)
            .compactMap(\.value)
        XCTAssertEqual(streams.count, 2)
        XCTAssertEqual(streams[0].streamID, 10042)
        XCTAssertEqual(streams[0].name, "BBC One HD")
        XCTAssertNil(streams[0].iconURL)
        XCTAssertEqual(streams[0].categoryID, "3")
        XCTAssertTrue(streams[0].hasArchive)
        XCTAssertEqual(streams[0].archiveDays, 7)
        XCTAssertEqual(streams[1].number, 102)
        XCTAssertNil(streams[1].epgChannelID)
    }

    func testTwentyThousandChannelsDecode() throws {
        let data = LiveTVFixtures.streams(20_000, categories: 40)
        let started = Date()
        let streams = try JSONDecoder().decode([XtreamLiveStream].self, from: data)
        XCTAssertEqual(streams.count, 20_000)
        print("[LiveTV] decoded 20000 channels (\(data.count) bytes) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    }

    func testShortEPGBase64() throws {
        let title = Data("Good Morning Britain".utf8).base64EncodedString()
        let desc = Data("News & weather".utf8).base64EncodedString()
        let data = Data("""
        {"epg_listings":[{"id":"1","title":"\(title)","description":"\(desc)","start":"2026-12-08 06:00:00",
          "end":"2026-12-08 09:30:00","start_timestamp":"1796709600","stop_timestamp":"1796722200","has_archive":1},
          {"title":"broken","start_timestamp":"5","stop_timestamp":"1"}]}
        """.utf8)
        let epg = try JSONDecoder().decode(XtreamShortEPG.self, from: data)
        XCTAssertEqual(epg.listings.count, 1)
        XCTAssertEqual(epg.listings[0].title, "Good Morning Britain")
        XCTAssertEqual(epg.listings[0].description, "News & weather")
        XCTAssertTrue(epg.listings[0].hasArchive)
        XCTAssertEqual(epg.listings[0].stop.timeIntervalSince(epg.listings[0].start), 3.5 * 3600)
    }

    /// `{}` from get_live_streams is a panel glitch, never "no channels":
    /// taking it as empty would delete the whole lineup.
    func testObjectInsteadOfStreamArrayIsInvalid() throws {
        for body in ["{}", #"{"user_info":{"auth":0}}"#, "null", ""] {
            XCTAssertThrowsError(
                try XtreamClient.decodeArray(Data(body.utf8), objectMeansEmpty: false) as [XtreamLiveStream]
            ) { XCTAssertEqual($0 as? XtreamError, .invalidResponse, body) }
        }
        let categories: [XtreamCategory] = try XtreamClient.decodeArray(Data("{}".utf8), objectMeansEmpty: true)
        XCTAssertTrue(categories.isEmpty)
    }
}
#endif
