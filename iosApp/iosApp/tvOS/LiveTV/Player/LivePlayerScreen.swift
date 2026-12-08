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
    /// Whether `programme` can play from its start on `channel`: it has
    /// started, the channel has an archive, catch-up is on, and the start is
    /// inside the provider's archive window.
    static func catchUpAvailable(channel: LiveTVChannel, programme: LiveTVProgramme?, now: Date = Date()) -> Bool {
        guard let programme, programme.start <= now, channel.hasArchive, LiveTVSettings.shared.catchUpEnabled
        else { return false }
        let oldest = now.addingTimeInterval(-TimeInterval(max(channel.archiveDays, 0)) * 86_400)
        return programme.start >= oldest
    }

    /// Watch Live / Start Over / Play from Start / a programme cell.
    ///
    /// A programme plays from its start when that was asked for (Start Over)
    /// or it has already ended, and catch-up allows it. Everything else
    /// (airing, upcoming, or ended without catch-up) plays the channel live,
    /// so pressing a cell always plays something.
    static func make(channel: LiveTVChannel, programme: LiveTVProgramme?, fromStart: Bool,
                     lineup: [LiveTVChannel], now: Date = Date()) -> LiveTVPlaybackRequest {
        if let programme, fromStart || programme.stop <= now,
           catchUpAvailable(channel: channel, programme: programme, now: now) {
            return LiveTVPlaybackRequest(channel: channel, lineup: lineup, mode: .catchUp(programme))
        }
        return LiveTVPlaybackRequest(channel: channel, lineup: lineup, mode: .live)
    }
}
#endif
