#if os(tvOS)
import XCTest
@testable import Silo

/// Crash reports stay few, recent and small (storage on an Apple TV is short).
final class LiveTVCrashRecorderTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("crashes-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testKeepsTheNewestFiveFromTheLastWeek() throws {
        let now = Int(Date().timeIntervalSince1970)
        // Seven recent reports and one older than a week.
        for age in 0..<7 {
            try Data("report \(age)".utf8).write(to: directory.appendingPathComponent("crash-\(now - age * 60).txt"))
        }
        try Data("old".utf8).write(to: directory.appendingPathComponent("crash-\(now - 8 * 86_400).txt"))

        let reports = LiveTVCrashRecorder.reports(directory: directory)
        XCTAssertEqual(reports, (0..<LiveTVCrashRecorder.keep).map { "report \($0)" }, "newest first, five at most")
        let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(left.count, LiveTVCrashRecorder.keep, "the rest are deleted")

        LiveTVCrashRecorder.clear(directory: directory)
        XCTAssertTrue(LiveTVCrashRecorder.reports(directory: directory).isEmpty)
    }

    func testTheReportsTakeAtMostAThirdOfAMegabyte() {
        XCTAssertLessThanOrEqual(LiveTVCrashRecorder.keep * LiveTVCrashRecorder.maxReportBytes, 320 * 1024)
    }
}
#endif
