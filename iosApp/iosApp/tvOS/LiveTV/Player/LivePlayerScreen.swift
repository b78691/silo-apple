#if os(tvOS)
import AetherEngine
import SwiftUI

/// Owns one engine and one player model for a playback request.
struct LivePlayerScreen: View {
    let request: LiveTVPlaybackRequest
    /// The guide the player's Guide / Channels overlay shows.
    let guideModel: LiveTVGuideModel
    var onClose: () -> Void

    @State private var model: LivePlayerModel?

    var body: some View {
        Group {
            if let model {
                LivePlayerView(model: model, guideModel: guideModel, onClose: onClose)
            } else {
                Color.black
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard model == nil else { return }
            model = LivePlayerModel(request: request, engine: try? AetherEngine(), guide: guideModel.source)
        }
    }
}

extension LiveTVPlaybackRequest {
    /// Watch Live / Start Over / Play from Start / a programme cell.
    static func make(channel: LiveTVChannel, programme: LiveTVProgramme?, fromStart: Bool,
                     lineup: [LiveTVChannel], now: Date = Date()) -> LiveTVPlaybackRequest? {
        if let programme, programme.start > now { return nil } // upcoming: nothing to play yet
        if fromStart, channel.hasArchive, LiveTVSettings.shared.catchUpEnabled, let programme {
            // Catch-up only inside the provider's archive window.
            let oldest = now.addingTimeInterval(-TimeInterval(max(channel.archiveDays, 0)) * 86_400)
            if programme.start >= oldest {
                return LiveTVPlaybackRequest(channel: channel, lineup: lineup, mode: .catchUp(programme))
            }
        }
        if let programme, programme.stop <= now {
            // A past programme on a channel without catch-up can't be played.
            return nil
        }
        return LiveTVPlaybackRequest(channel: channel, lineup: lineup, mode: .live)
    }
}
#endif
