#if os(tvOS)
import XCTest
@testable import Silo

/// The playback log: what it writes, what it never writes, and that it stays
/// small and 24 hours long.
final class LiveTVPlaybackLogTests: XCTestCase {
    private var directory: URL!
    private var now = Date(timeIntervalSince1970: 1_797_000_000)

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("playlog-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func makeLog() -> LiveTVPlaybackLog {
        LiveTVPlaybackLog(directory: directory, clock: { [unowned self] in self.now })
    }

    private func body(_ log: LiveTVPlaybackLog) -> [String] {
        log.exportText(now: now).split(separator: "\n").map(String.init).filter { $0.first?.isNumber == true }
    }

    func testLinesAreWrittenInOrderWithTheirArea() {
        let log = makeLog()
        log.log("player", "load")
        now += 0.5
        log.log("engine.session", "segment 3")
        let lines = body(log)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasSuffix("[player] load"))
        XCTAssertTrue(lines[1].hasSuffix("[engine.session] segment 3"))
        XCTAssertTrue(log.exportText(now: now).hasPrefix("Silo Live TV playback log"))
    }

    func testAddressesNeverReachTheLog() {
        let log = makeLog()
        log.log("player", "opening http://line.example.tv:8080/live/alice/s3cret/12345.ts now")
        log.log("engine", "GET http://127.0.0.1:52011/seg/7.ts?src=http%3A%2F%2Fline.example.tv")
        let text = body(log).joined(separator: "\n")
        XCTAssertFalse(text.contains("line.example.tv"))
        XCTAssertFalse(text.contains("alice"))
        XCTAssertFalse(text.contains("s3cret"))
        XCTAssertTrue(text.contains("<url live stream .ts>"))
        XCTAssertTrue(text.contains("loopback:52011/seg/7.ts?…"), "the engine's own server keeps its path, not its query")
    }

    func testARepeatedLineIsWrittenOnceWithACount() {
        let log = makeLog()
        for _ in 0..<5 { log.log("engine", "waiting for data") }
        log.log("engine", "data arrived")
        let lines = body(log)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[1].hasSuffix("previous line repeated 4 more times"))
    }

    func testAFloodIsCappedPerSecond() {
        let log = makeLog()
        for i in 0..<(LiveTVPlaybackLog.maxLinesPerSecond + 10) { log.log("engine", "line \(i)") }
        now += 1
        log.log("player", "next second")
        let lines = body(log)
        XCTAssertEqual(lines.count, LiveTVPlaybackLog.maxLinesPerSecond + 2)
        XCTAssertTrue(lines.contains { $0.hasSuffix("10 lines dropped (over \(LiveTVPlaybackLog.maxLinesPerSecond)/s)") })
    }

    func testLongLinesAreCut() {
        let log = makeLog()
        log.log("engine", String(repeating: "x", count: 5_000))
        let line = body(log)[0]
        XCTAssertLessThan(line.count, LiveTVPlaybackLog.maxLineLength + 80)
        XCTAssertTrue(line.hasSuffix("…"))
    }

    func testFilesOlderThanADayAreDeleted() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = directory.appendingPathComponent("playback-\(LiveTVPlaybackLog.hourKey(now - 26 * 3600)).log")
        try Data("2020-01-01T00:00:00.000Z [player] old\n".utf8).write(to: old)
        let log = makeLog()
        log.log("player", "new")
        let lines = body(log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(lines.count, 1)
    }

    func testTheWholeLogStaysUnderItsCap() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let chunk = Data(repeating: 0x61, count: LiveTVPlaybackLog.maxSegmentBytes)
        for hoursAgo in (1...6).reversed() {
            let file = directory.appendingPathComponent("playback-\(LiveTVPlaybackLog.hourKey(now - Double(hoursAgo) * 3600)).log")
            try chunk.write(to: file)
        }
        let log = makeLog()
        XCTAssertLessThanOrEqual(log.sizeOnDisk(), 6 * LiveTVPlaybackLog.maxSegmentBytes)
        _ = log.exportText(now: now)
        XCTAssertLessThanOrEqual(log.sizeOnDisk(), LiveTVPlaybackLog.maxTotalBytes)
        let newest = directory.appendingPathComponent("playback-\(LiveTVPlaybackLog.hourKey(now - 3600)).log")
        XCTAssertTrue(FileManager.default.fileExists(atPath: newest.path), "the oldest go first")
    }

    func testClearEmptiesIt() {
        let log = makeLog()
        log.log("player", "something")
        log.clear()
        XCTAssertEqual(body(log), [])
        XCTAssertEqual(log.sizeOnDisk(), 0)
    }

    func testHourKeysSortByTime() {
        XCTAssertEqual(LiveTVPlaybackLog.hourKey(Date(timeIntervalSince1970: 0)), "1970010100")
        XCTAssertLessThan(LiveTVPlaybackLog.hourKey(now), LiveTVPlaybackLog.hourKey(now + 3600))
    }
}
#endif
