#if os(tvOS)
import AetherEngine
import XCTest
@testable import Silo

/// §4: the `TrueHDObjectAudio` trait is built in, so Silo's existing TrueHD
/// Atmos setting appears and Live TV asks for APAC 7.1.4 when it is on.
final class LiveTVTrueHDTests: XCTestCase {
    func testTrueHDObjectAudioIsBuiltIn() {
        let builtIn = AetherEngine.OptionalComponent.trueHDObjectAudio.isBuiltIn
        print("[LiveTV] TrueHDObjectAudio built in: \(builtIn); AetherObjectAudioPolicy.isAvailable: \(AetherObjectAudioPolicy.isAvailable)")
        XCTAssertTrue(builtIn)
        XCTAssertTrue(AetherObjectAudioPolicy.isAvailable, "Silo's Playback › TrueHD Atmos row is shown when this is true")
    }

    func testLiveTVRequestsAPACWhenEnabled() {
        XCTAssertEqual(AetherObjectAudioPolicy.rendering(enabled: true), .apac(.l714))
        XCTAssertEqual(AetherObjectAudioPolicy.rendering(enabled: false), .off)
    }
}
#endif
