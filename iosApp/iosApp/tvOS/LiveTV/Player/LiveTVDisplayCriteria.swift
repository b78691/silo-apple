#if os(tvOS)
import AVFoundation
import AVKit
import CoreMedia
import UIKit

/// Frame-rate matching for live channels.
///
/// AetherEngine switches the TV for every source it probes (MPEG-TS) and
/// for HDR, but an SDR HLS channel goes straight to AVPlayer and the engine
/// leaves the panel alone there, so most HLS channels would play at the
/// menu's refresh rate (a 50 fps UK channel judders on a 60 Hz panel). Once
/// such a channel plays, the player asks for its rate here: a rate-only
/// criteria, the same kind the engine writes for SDR. tvOS honours it only
/// while Match Content › Frame Rate is on in Apple TV Settings.
@MainActor
enum LiveTVDisplayCriteria {
    /// The criteria this player wrote last and the rate it asked for. A later
    /// write by anyone else replaces the object, which is how ours is told
    /// apart from the engine's.
    private static var written: (criteria: AVDisplayCriteria, rate: Double)?

    /// Panel rates a stream's measured rate snaps to: the broadcast and film
    /// rates tvOS has display modes for.
    nonisolated static let standardRates: [Double] = [23.976, 24, 25, 29.97, 30, 50, 59.94, 60]

    /// The standard rate within 1% of `rate`, or nil for an unknown or odd
    /// rate (then the panel is left as it is rather than guessed at).
    nonisolated static func snapped(_ rate: Double) -> Double? {
        guard rate.isFinite, rate > 1 else { return nil }
        guard let nearest = standardRates.min(by: { abs($0 - rate) < abs($1 - rate) }) else { return nil }
        return abs(nearest - rate) / rate <= 0.01 ? nearest : nil
    }

    private static var displayManager: AVDisplayManager? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            let window = windowScene.windows.first(where: \.isKeyWindow) ?? windowScene.windows.first
            if let manager = window?.avDisplayManager { return manager }
        }
        return nil
    }

    /// Asks the panel for `rate` (snapped) on an SDR channel. Does nothing
    /// when Match Content is off, the rate is unknown, or this player's own
    /// criteria for the same rate are still in place (zapping between
    /// channels of one rate never switches the TV twice).
    static func matchRate(_ rate: Double) {
        guard let target = snapped(rate), let manager = displayManager,
              manager.isDisplayCriteriaMatchingEnabled
        else { return }
        if let written, manager.preferredDisplayCriteria === written.criteria, written.rate == target { return }
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCMVideoCodecType_H264,
                                       width: 1920, height: 1080, extensions: nil,
                                       formatDescriptionOut: &description)
        guard let description else { return }
        let criteria = AVDisplayCriteria(refreshRate: Float(target), formatDescription: description)
        manager.preferredDisplayCriteria = criteria
        written = (criteria, target)
    }

    /// Leaving the player: hands the panel back to the menu's mode if this
    /// player's criteria are still the ones in place.
    static func release() {
        defer { written = nil }
        guard let written, let manager = displayManager, manager.preferredDisplayCriteria === written.criteria
        else { return }
        manager.preferredDisplayCriteria = nil
    }
}
#endif
