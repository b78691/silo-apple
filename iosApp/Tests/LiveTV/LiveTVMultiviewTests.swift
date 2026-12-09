#if os(tvOS)
import AetherEngine
import XCTest
@testable import Silo

/// Multiview's layouts and the TV mode it asks for.
@MainActor
final class LiveTVMultiviewTests: XCTestCase {
    private typealias Slot = LiveTVMultiviewView.Slot
    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    private func ids(_ n: Int) -> [Slot] { (0..<n).map { _ in Slot.tile(UUID()) } }

    private func assertOnScreenWithoutOverlap(_ frames: [Slot: CGRect], file: StaticString = #filePath, line: UInt = #line) {
        let rects = Array(frames.values)
        for (i, a) in rects.enumerated() {
            XCTAssertTrue(screen.contains(a), "\(a) is off screen", file: file, line: line)
            for b in rects.dropFirst(i + 1) {
                XCTAssertFalse(a.intersects(b), "\(a) overlaps \(b)", file: file, line: line)
            }
        }
    }

    func testGridLayoutsFitTheScreen() {
        for n in 1...4 {
            var slots = ids(n)
            if n < 4 { slots.append(.empty) }
            let frames = LiveTVMultiviewView.frames(for: slots, main: nil, layout: .grid, trayOpen: false)
            XCTAssertEqual(frames.count, slots.count)
            assertOnScreenWithoutOverlap(frames)
        }
    }

    func testFocusLayoutPutsTheMainPictureLeftAndLargest() {
        let slots = ids(4)
        let main = slots[2]
        let frames = LiveTVMultiviewView.frames(for: slots, main: main, layout: .focus, trayOpen: false)
        assertOnScreenWithoutOverlap(frames)
        let big = try! XCTUnwrap(frames[main])
        for (slot, rect) in frames where slot != main {
            XCTAssertLessThan(rect.width, big.width)
            XCTAssertGreaterThan(rect.minX, big.maxX)
        }
        XCTAssertEqual(big.width / big.height, 16 / 9, accuracy: 0.01, "pictures keep 16:9")
    }

    func testWithTheTrayUpEveryPictureSitsAboveIt() {
        var slots = ids(3)
        slots.append(.empty)
        let frames = LiveTVMultiviewView.frames(for: slots, main: nil, layout: .focus, trayOpen: true)
        assertOnScreenWithoutOverlap(frames)
        for rect in frames.values { XCTAssertLessThanOrEqual(rect.maxY, 1080 - 470) }
    }

    func testTheMenuStaysOnScreen() {
        let corner = LiveTVMultiviewView.menuCentre(for: CGRect(x: 1440, y: 900, width: 440, height: 160))
        XCTAssertLessThanOrEqual(corner.x + 260, 1920)
        XCTAssertLessThanOrEqual(corner.y, 750)
    }

    func testTheTVModeFollowsTheSource() {
        XCTAssertEqual(LiveTVMultiviewModel.range(for: .sdr, hdrAllowed: true), .sdr)
        XCTAssertEqual(LiveTVMultiviewModel.range(for: .hdr10, hdrAllowed: true), .pq)
        XCTAssertEqual(LiveTVMultiviewModel.range(for: .dolbyVision, hdrAllowed: true), .pq, "Dolby Vision asks for its HDR10 base")
        XCTAssertEqual(LiveTVMultiviewModel.range(for: .hlg, hdrAllowed: true), .hlg)
        XCTAssertEqual(LiveTVMultiviewModel.range(for: .hdr10, hdrAllowed: false), .sdr, "Silo's HDR setting off")
    }

    func testPicturesNeverSwitchTheTVThemselves() {
        let options = LiveTVMultiviewModel.options(userAgent: "Silo")
        XCTAssertEqual(options.displayCriteriaOwner, .host)
        XCTAssertFalse(options.matchContentEnabled)
        XCTAssertFalse(options.attemptsHDRMasterOnUnprovenPanel)
        XCTAssertTrue(options.isLive)
    }
}
#endif
