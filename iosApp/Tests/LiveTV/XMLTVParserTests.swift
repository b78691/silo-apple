#if os(tvOS)
import XCTest
@testable import Silo

final class XMLTVParserTests: XCTestCase {
    private let sample = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE tv SYSTEM "xmltv.dtd">
    <tv generator-info-name="test">
      <channel id="BBCOne.uk">
        <display-name lang="en">BBC One HD</display-name>
        <icon src="http://x/1.png"/>
      </channel>
      <channel id='itv1.uk'><display-name>ITV1</display-name></channel>
      <programme start="20261208060000 +0000" stop="20261208091500 +0000" channel="BBCOne.uk">
        <title lang="en">Breakfast</title>
        <sub-title>Monday</sub-title>
        <desc lang="en">News &amp; weather &#8211; live &lt;b&gt;</desc>
        <credits><presenter>Someone</presenter></credits>
        <icon src="http://x/p.png" />
      </programme>
      <programme channel="itv1.uk" stop="20261208093000 +0100" start="20261208060000 +0100">
        <title><![CDATA[Good Morning <Britain>]]></title>
        <desc/>
      </programme>
      <programme start="20261208093000" stop="20261208100000" channel="itv1.uk"><title>Lorraine</title></programme>
      <programme start="bad" stop="20261208100000" channel="itv1.uk"><title>Broken</title></programme>
    </tv>
    """

    private func parse(_ text: String, chunk: Int) -> ([XMLTVStreamParser.Event], Int) {
        let parser = XMLTVStreamParser()
        var events: [XMLTVStreamParser.Event] = []
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + chunk, bytes.count)
            bytes[offset..<end].withUnsafeBytes { parser.feed($0) { events.append($0) } }
            offset = end
        }
        parser.finish { events.append($0) }
        return (events, parser.malformedElements)
    }

    func testParsesChannelsAndProgrammes() {
        let (events, malformed) = parse(sample, chunk: 1 << 20)
        XCTAssertEqual(malformed, 1)
        XCTAssertEqual(events.count, 5)
        XCTAssertEqual(events[0], .channel(id: "BBCOne.uk", displayName: "BBC One HD"))
        XCTAssertEqual(events[1], .channel(id: "itv1.uk", displayName: "ITV1"))
        guard case .programme(let breakfast) = events[2], case .programme(let gmb) = events[3],
              case .programme(let lorraine) = events[4] else { return XCTFail("expected programmes") }
        XCTAssertEqual(breakfast.channelID, "BBCOne.uk")
        XCTAssertEqual(breakfast.title, "Breakfast")
        XCTAssertEqual(breakfast.subtitle, "Monday")
        XCTAssertEqual(breakfast.description, "News & weather \u{2013} live <b>")
        XCTAssertEqual(breakfast.start, Date(timeIntervalSince1970: 1_796_709_600))
        XCTAssertEqual(breakfast.stop.timeIntervalSince(breakfast.start), 3.25 * 3600)
        XCTAssertEqual(gmb.title, "Good Morning <Britain>")
        XCTAssertNil(gmb.description)
        // +0100: 06:00 local is 05:00 UTC.
        XCTAssertEqual(gmb.start, Date(timeIntervalSince1970: 1_796_709_600 - 3600))
        // No offset means UTC.
        XCTAssertEqual(lorraine.start, Date(timeIntervalSince1970: 1_796_709_600 + 3.5 * 3600))
    }

    func testChunkBoundariesDoNotMatter() {
        let (whole, _) = parse(sample, chunk: 1 << 20)
        for chunk in [1, 2, 3, 7, 13, 64, 333] {
            let (split, _) = parse(sample, chunk: chunk)
            XCTAssertEqual(split, whole, "chunk \(chunk)")
        }
    }

    func testDescriptionsAreCapped() {
        let long = String(repeating: "word ", count: 400)
        let text = #"<tv><programme start="20261208060000" stop="20261208070000" channel="a"><title>T</title><desc>\#(long)</desc></programme></tv>"#
        let (events, _) = parse(text, chunk: 50)
        guard case .programme(let p) = events.first else { return XCTFail() }
        XCTAssertLessThanOrEqual(p.description?.count ?? 0, 600)
    }

    func testNewAndLiveMarkers() {
        func programme(_ body: String) -> XMLTVProgrammeRecord? {
            let text = #"<tv><programme start="20261208060000" stop="20261208070000" channel="a">"# + body + "</programme></tv>"
            let (events, _) = parse(text, chunk: 7)
            guard case .programme(let p) = events.first else { return nil }
            return p
        }
        XCTAssertEqual(programme("<title>Plain</title><previously-shown/>")?.flags, [])
        XCTAssertEqual(programme("<title>Drama</title><new />")?.flags, .new)
        XCTAssertEqual(programme("<title>Drama</title><premiere>Series premiere</premiere>")?.flags, .new)
        XCTAssertEqual(programme("<title>Match</title><live/>")?.flags, .live)
        XCTAssertEqual(programme("<title>Match</title><new/><live></live>")?.flags, [.new, .live])
        // <news…> and <livestream> are not markers.
        XCTAssertEqual(programme("<title>T</title><newsletter/><livestream/>")?.flags, [])
        // The genre is the first category; any category can say Live.
        let both = programme("<title>Match</title><category>Sports</category><category>Live</category>")
        XCTAssertEqual(both?.category, "Sports")
        XCTAssertEqual(both?.flags, .live)
        XCTAssertEqual(programme("<title>Live: Arsenal v Chelsea</title>")?.flags, .live)
        XCTAssertEqual(programme("<title>Drama</title><sub-title>New</sub-title>")?.flags, .new)
    }

    func testTitleMarkers() {
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "Live: Premier League"), .live)
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "LIVE Premier League Football"), .live)
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "Snooker (Live)"), .live)
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "Doctor Who [New]"), .new)
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "New: Taskmaster"), .new)
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "Live at the Apollo"), [])
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "LIVE AT THE APOLLO"), [])
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "New Tricks"), [])
        XCTAssertEqual(LiveTVProgrammeFlags.from(title: "Morning Live"), [])

        XCTAssertEqual(LiveTVProgrammeFlags.strippingMarkers(from: "Live: Arsenal v Chelsea", flags: .live), "Arsenal v Chelsea")
        XCTAssertEqual(LiveTVProgrammeFlags.strippingMarkers(from: "LIVE Premier League", flags: .live), "Premier League")
        XCTAssertEqual(LiveTVProgrammeFlags.strippingMarkers(from: "Doctor Who [New]", flags: .new), "Doctor Who")
        XCTAssertEqual(LiveTVProgrammeFlags.strippingMarkers(from: "Snooker - Live", flags: .live), "Snooker")
        // Flagged by <live/>, the title itself is left alone.
        XCTAssertEqual(LiveTVProgrammeFlags.strippingMarkers(from: "Live at the Apollo", flags: .live), "Live at the Apollo")
        XCTAssertEqual(LiveTVProgrammeFlags.strippingMarkers(from: "Live:", flags: .live), "Live:")
    }

    func testLatin1Guide() {
        var bytes = Array(#"<?xml version="1.0" encoding="ISO-8859-1"?><tv><programme start="20261208060000" stop="20261208070000" channel="a"><title>Caf"#.utf8)
        bytes.append(0xE9) // é in Latin-1
        bytes += Array("</title></programme></tv>".utf8)
        let parser = XMLTVStreamParser()
        var events: [XMLTVStreamParser.Event] = []
        bytes.withUnsafeBytes { parser.feed($0) { events.append($0) } }
        parser.finish { events.append($0) }
        guard case .programme(let p) = events.first else { return XCTFail() }
        XCTAssertEqual(p.title, "Café")
    }

    /// Raw Latin-1 bytes next to an entity that decodes outside ASCII.
    func testLatin1GuideWithEntities() {
        var bytes = Array(#"<?xml version="1.0" encoding="ISO-8859-1"?><tv><programme start="20261208060000" stop="20261208070000" channel="a"><title>Caf"#.utf8)
        bytes.append(0xE9) // é in Latin-1
        bytes += Array("&#8217;s &amp; <![CDATA[Cr".utf8)
        bytes.append(0xE8) // è in Latin-1, inside CDATA
        bytes += Array("me]]></title></programme></tv>".utf8)
        let parser = XMLTVStreamParser()
        var events: [XMLTVStreamParser.Event] = []
        bytes.withUnsafeBytes { parser.feed($0) { events.append($0) } }
        parser.finish { events.append($0) }
        guard case .programme(let p) = events.first else { return XCTFail() }
        XCTAssertEqual(p.title, "Café\u{2019}s & Crème")
    }

    func testGzipStreamsInChunks() throws {
        let xml = Data(LiveTVFixtures.xmltv(channels: 20, from: Date(timeIntervalSince1970: 1_796_716_800), hours: 24).utf8)
        let gz = LiveTVFixtures.gzip(xml)
        XCTAssertTrue(GzipDecoder.isGzip(gz))
        let decoder = try GzipDecoder()
        var out = Data()
        var offset = 0
        while offset < gz.count {
            let end = min(offset + 997, gz.count)
            try decoder.decompress(gz.subdata(in: offset..<end)) { out.append(contentsOf: $0) }
            offset = end
        }
        try decoder.finish { out.append(contentsOf: $0) }
        XCTAssertEqual(out, xml)
    }

    func testXMLTVTimeFormats() {
        let base = Date(timeIntervalSince1970: 1_796_709_600) // 2026-12-08 06:00 UTC
        XCTAssertEqual(XMLTVTime.parse("20261208060000 +0000"), base)
        XCTAssertEqual(XMLTVTime.parse("20261208060000"), base)
        XCTAssertEqual(XMLTVTime.parse("202612080600"), base)
        XCTAssertEqual(XMLTVTime.parse("20261208070000 +0100"), base)
        XCTAssertEqual(XMLTVTime.parse("20261208010000 -0500"), base)
        XCTAssertEqual(XMLTVTime.parse("20261208073000 +01:30"), base)
        XCTAssertNil(XMLTVTime.parse("2026"))
        XCTAssertNil(XMLTVTime.parse("20261308060000"))
        // An hours-only offset counts; days past the month's end are no date.
        XCTAssertEqual(XMLTVTime.parse("20261208070000 +01"), base)
        XCTAssertEqual(XMLTVTime.parse("20261208010000 -05"), base)
        XCTAssertNil(XMLTVTime.parse("20260231060000"))
        XCTAssertNil(XMLTVTime.parse("20270229000000"))
        XCTAssertNil(XMLTVTime.parse("20261131060000"))
        // Leap day and year boundary.
        XCTAssertEqual(XMLTVTime.parse("20280229000000"), Date(timeIntervalSince1970: 1_835_395_200))
        XCTAssertEqual(XMLTVTime.parse("20270101000000 +0000"), Date(timeIntervalSince1970: 1_798_761_600))
    }
}
#endif
