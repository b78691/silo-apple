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

    // MARK: Changing sizes

    private func assertFits(_ sizing: LiveTVMultiviewSizing, file: StaticString = #filePath, line: UInt = #line) {
        let rects = sizing.frames()
        XCTAssertEqual(rects.count, sizing.scales.count + (sizing.hasEmpty ? 1 : 0), file: file, line: line)
        for (i, a) in rects.enumerated() {
            XCTAssertTrue(screen.insetBy(dx: -0.01, dy: -0.01).contains(a), "\(a) is off screen", file: file, line: line)
            XCTAssertEqual(a.width / a.height, 16 / 9, accuracy: 0.001, file: file, line: line)
            for b in rects.dropFirst(i + 1) {
                XCTAssertFalse(a.insetBy(dx: 0.01, dy: 0.01).intersects(b), "\(a) overlaps \(b)", file: file, line: line)
            }
        }
    }

    func testUnchangedSizesMatchTheLayouts() {
        let slots = ids(4)
        let grid = LiveTVMultiviewView.frames(for: slots, main: nil, layout: .grid, trayOpen: false)
        for (slot, rect) in zip(slots, LiveTVMultiviewSizing(scales: [1, 1, 1, 1]).frames()) {
            XCTAssertEqual(rect.minX, grid[slot]!.minX, accuracy: 0.5)
            XCTAssertEqual(rect.minY, grid[slot]!.minY, accuracy: 0.5)
            XCTAssertEqual(rect.width, grid[slot]!.width, accuracy: 0.5)
        }
        let focus = LiveTVMultiviewView.frames(for: slots, main: slots[0], layout: .focus, trayOpen: false)
        for (slot, rect) in zip(slots, LiveTVMultiviewSizing(scales: [1, 1, 1, 1], mainIndex: 0).frames()) {
            XCTAssertEqual(rect.minX, focus[slot]!.minX, accuracy: 0.5)
            XCTAssertEqual(rect.width, focus[slot]!.width, accuracy: 0.5)
        }
    }

    /// Each press makes the picture ten per cent of its own size bigger and
    /// the others smaller, together; going back undoes it.
    func testAPictureGrowsTenPerCentAPressAndTheOthersMakeRoom() throws {
        var sizing = LiveTVMultiviewSizing(scales: [1, 1, 1, 1])
        let start = sizing.frames()[2].width
        for press in 1...3 {
            sizing.scales = try XCTUnwrap(sizing.resized(2, by: LiveTVMultiviewSizing.step))
            assertFits(sizing)
            XCTAssertEqual(sizing.frames()[2].width, start * (1 + 0.1 * CGFloat(press)), accuracy: 0.5)
            XCTAssertLessThan(sizing.scales[0], 1)
            XCTAssertEqual(sizing.scales[0], sizing.scales[1], accuracy: 0.0001)
            XCTAssertEqual(sizing.scales[0], sizing.scales[3], accuracy: 0.0001)
        }
        for _ in 1...3 { sizing.scales = try XCTUnwrap(sizing.resized(2, by: -LiveTVMultiviewSizing.step)) }
        for scale in sizing.scales { XCTAssertEqual(scale, 1, accuracy: 0.001) }
    }

    /// However the presses fall, everything stays on screen, apart, 16:9 and
    /// no smaller than the smallest size, and growing stops in the end.
    func testAnyRunOfPressesFits() {
        for count in 2...4 {
            for main in [nil, 0, count - 1] as [Int?] {
                var sizing = LiveTVMultiviewSizing(scales: Array(repeating: 1, count: count), mainIndex: main,
                                                   hasEmpty: count < 4)
                for press in 0..<60 {
                    let picture = (press * 7 + press / 5) % count
                    if let next = sizing.resized(picture, by: press % 3 == 0 ? -0.1 : 0.1) { sizing.scales = next }
                    assertFits(sizing)
                    for (i, scale) in sizing.scales.enumerated() {
                        XCTAssertGreaterThanOrEqual(sizing.baseWidth(i) * scale, LiveTVMultiviewSizing.minWidth - 1)
                    }
                }
                var presses = 0
                while let next = sizing.resized(0, by: 0.1), presses < 100 { sizing.scales = next; presses += 1 }
                XCTAssertLessThan(presses, 100)
            }
        }
    }

    /// Sizes that no longer fit (another picture came in) shrink together.
    func testSizesThatNoLongerFitShrinkTogether() {
        let sizing = LiveTVMultiviewSizing(scales: [1.5, 1, 1, 1])
        let fitted = sizing.fitted()
        XCTAssertLessThan(fitted[0], 1.5)
        XCTAssertEqual(fitted[0] / fitted[1], 1.5, accuracy: 0.0001)
        assertFits(sizing)
        // "Add channel" keeps its own small size while they do.
        assertFits(LiveTVMultiviewSizing(scales: [1.7, 1.2, 1], hasEmpty: true))
        assertFits(LiveTVMultiviewSizing(scales: [1.2, 1.9], mainIndex: 0, hasEmpty: true))
    }

    /// A set saved before sizes could be changed still opens.
    func testASetWithoutSizesStillReads() throws {
        let old = #"{"id":"s","name":"Set","channels":[{"accountID":"a","streamID":1}],"layout":"grid","mainIndex":0}"#
        let set = try JSONDecoder().decode(LiveTVMultiviewSet.self, from: Data(old.utf8))
        XCTAssertNil(set.sizes)
        var sized = set
        sized.sizes = [130, 70]
        XCTAssertEqual(try JSONDecoder().decode(LiveTVMultiviewSet.self, from: JSONEncoder().encode(sized)), sized)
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
