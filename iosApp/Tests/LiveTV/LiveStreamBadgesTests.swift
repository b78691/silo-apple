#if os(tvOS)
import AetherEngine
import XCTest
@testable import Silo

final class LiveStreamBadgesTests: XCTestCase {
    func testResolutionTiers() {
        typealias B = LiveStreamBadges
        XCTAssertEqual(B.resolution(width: 720, height: 480), .sd)
        XCTAssertEqual(B.resolution(width: 720, height: 576), .sd)
        XCTAssertEqual(B.resolution(width: 1024, height: 576), .sd)
        XCTAssertEqual(B.resolution(width: 1280, height: 720), .hd)
        XCTAssertEqual(B.resolution(width: 1920, height: 1080), .fhd)
        XCTAssertEqual(B.resolution(width: 1440, height: 1080), .fhd)
        XCTAssertEqual(B.resolution(width: 1920, height: 800), .fhd)
        XCTAssertEqual(B.resolution(width: 1920, height: 1088), .fhd)
        XCTAssertEqual(B.resolution(width: 2560, height: 1440), .uhd)
        XCTAssertEqual(B.resolution(width: 3840, height: 2160), .uhd)
        XCTAssertEqual(B.resolution(width: 3840, height: 1600), .uhd)
        XCTAssertNil(B.resolution(width: 0, height: 0))
    }

    func testFrameRateShowsTheRealRateWithNTSCRoundedUp() {
        typealias B = LiveStreamBadges
        XCTAssertEqual(B.roundedFPS(23.976), 24)
        XCTAssertEqual(B.roundedFPS(24), 24)
        XCTAssertEqual(B.roundedFPS(25), 25)
        XCTAssertEqual(B.roundedFPS(24.99), 25)
        XCTAssertEqual(B.roundedFPS(29), 30)
        XCTAssertEqual(B.roundedFPS(29.97), 30)
        XCTAssertEqual(B.roundedFPS(59), 60)
        XCTAssertEqual(B.roundedFPS(48), 48)
        XCTAssertEqual(B.roundedFPS(30), 30)
        XCTAssertEqual(B.roundedFPS(30.0001), 30)
        XCTAssertEqual(B.roundedFPS(50), 50)
        XCTAssertEqual(B.roundedFPS(59.94), 60)
        XCTAssertEqual(B.roundedFPS(60), 60)
        XCTAssertEqual(B.roundedFPS(119.88), 120)
        XCTAssertNil(B.roundedFPS(0))
        XCTAssertNil(B.roundedFPS(.nan))
    }

    func testHDRIsAnyNonSDRFormat() {
        for format in [VideoFormat.hdr10, .hdr10Plus, .hlg, .dolbyVision] {
            XCTAssertTrue(LiveStreamBadges(width: 3840, height: 2160, format: format, frameRate: 50).isHDR, "\(format)")
        }
        let sdr = LiveStreamBadges(width: 1920, height: 1080, format: .sdr, frameRate: 25)
        XCTAssertEqual(sdr, LiveStreamBadges(resolution: .fhd, isHDR: false, fps: 25))
    }

    func testAudioLayoutFromChannelCount() {
        typealias B = LiveStreamBadges
        XCTAssertEqual(B.audioLayout(channels: 2), .stereo)
        XCTAssertEqual(B.audioLayout(channels: 6), .surround51)
        XCTAssertEqual(B.audioLayout(channels: 8), .surround71)
        XCTAssertNil(B.audioLayout(channels: 0))
        XCTAssertNil(B.audioLayout(channels: 1))
        XCTAssertNil(B.audioLayout(channels: 3))
        let badges = LiveStreamBadges(width: 1920, height: 1080, format: .sdr, frameRate: 50, audioChannels: 6)
        XCTAssertEqual(badges, LiveStreamBadges(resolution: .fhd, fps: 50, audio: .surround51))
        XCTAssertFalse(LiveStreamBadges(width: 0, height: 0, format: .sdr, frameRate: nil, audioChannels: 2).isEmpty)
    }

    func testNothingKnownYetIsEmpty() {
        XCTAssertTrue(LiveStreamBadges(width: 0, height: 0, format: .sdr, frameRate: nil).isEmpty)
    }

    func testProviderPillOnlyWithMoreThanOnePlaylist() {
        func account(_ id: String, _ name: String) -> LiveTVAccount {
            LiveTVAccount(id: id, name: name, server: "http://example.test", username: "u", createdAt: Date())
        }
        let home = account("a", "Home Provider")
        let backup = account("b", "  Backup  ")
        XCTAssertNil(LivePlayerModel.providerName(accountID: "a", accounts: [home]))
        XCTAssertEqual(LivePlayerModel.providerName(accountID: "a", accounts: [home, backup]), "Home Provider")
        XCTAssertEqual(LivePlayerModel.providerName(accountID: "b", accounts: [home, backup]), "Backup")
        XCTAssertNil(LivePlayerModel.providerName(accountID: "missing", accounts: [home, backup]))
        XCTAssertNil(LivePlayerModel.providerName(accountID: "a", accounts: [account("a", " "), backup]))
    }
}
#endif
