#if os(tvOS)
import AetherEngine
import SwiftUI

/// The full-screen player and Multiview, for one playback request.
///
/// The player's Multiview button turns its channel into Multiview's first
/// picture; Full screen on a picture plays it here with the pictures put on
/// hold, and Back from that player returns to them. Back in Multiview plays
/// the selected picture full screen; Back from there closes the screen.
struct LivePlayerScreen: View {
    let request: LiveTVPlaybackRequest
    /// The guide the player's Guide / Channels overlay shows.
    let guideModel: LiveTVGuideModel
    /// The channel on screen when the player closed (nil from Multiview),
    /// so the guide can put its selector back on it.
    var onClose: (LiveTVChannel?) -> Void

    @State private var model: LivePlayerModel?
    @State private var multiview: LiveTVMultiviewModel?
    @State private var showsMultiview = false
    @State private var multiviewOpensTray = false

    var body: some View {
        Group {
            if showsMultiview, let multiview {
                LiveTVMultiviewView(model: multiview, opensTray: multiviewOpensTray,
                                    onFullScreen: { playFromMultiview($0) },
                                    onLeave: { leaveMultiview(playing: $0) })
            } else if let model {
                LivePlayerView(model: model, guideModel: guideModel, onMultiview: { enterMultiview() },
                               onClose: { closePlayer() })
                    .id(ObjectIdentifier(model))
            } else {
                Color.black
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard model == nil, multiview == nil else { return }
            if request.startsInMultiview {
                startMultiview(with: request.channel, adding: request.multiviewExtras)
            } else {
                // The guide's preview of this channel, when it was already
                // playing (`LiveTVGuidePreview.handOver`).
                var open: LiveTVOpenStream?
                if case .live = request.mode { open = LiveTVOpenStream.claim(request.channel) }
                model = LivePlayerModel(request: request, engine: open?.engine ?? (try? AetherEngine()), handedOver: open,
                                        guide: guideModel.source)
            }
        }
        .onDisappear {
            multiview?.end(keepDisplayMode: false)
        }
        // A reminded programme starting during Multiview (the player and the
        // guide announce theirs; without this one the reminder waited, held
        // back every later one, and came up late on leaving Multiview).
        .alert(LiveTVText.string("livetv.reminder.title", "Starting now"),
               isPresented: Binding(get: { showsMultiview && LiveTVReminders.shared.due != nil },
                                    set: { if !$0 { LiveTVReminders.shared.dismissDue() } }),
               presenting: LiveTVReminders.shared.due) { reminder in
            Button(LiveTVText.string("livetv.reminder.watch", "Watch")) { watchFromMultiview(reminder) }
            Button(LiveTVText.string("livetv.reminder.dismiss", "Dismiss"), role: .cancel) {}
        } message: { reminder in
            Text(verbatim: "\(reminder.title) · \(reminder.channelName)")
        }
    }

    /// Watch on a reminder in Multiview: the channel plays full screen, and
    /// Back returns to the pictures.
    private func watchFromMultiview(_ reminder: LiveTVReminder) {
        LiveTVReminders.shared.dismissDue()
        Task {
            guard let channel = (try? await LiveTVStore.shared.channels(
                accountID: reminder.accountID, streamIDs: [reminder.streamID]))?.first,
                  showsMultiview else { return }
            playFromMultiview(channel)
        }
    }

    /// A player for `channel`, zapping through the guide's lineup when the
    /// channel is in it.
    private func makePlayer(for channel: LiveTVChannel) -> LivePlayerModel {
        let sameAccount = channel.accountID == guideModel.source.accountID
        let lineup = sameAccount && guideModel.channels.contains { $0.streamID == channel.streamID }
            ? guideModel.channels : []
        let source: LiveTVGuideSource = sameAccount ? guideModel.source : LiveTVStoreGuideSource(accountID: channel.accountID)
        return LivePlayerModel(request: LiveTVPlaybackRequest(channel: channel, lineup: lineup, mode: .live),
                               engine: try? AetherEngine(), guide: source)
    }

    private func startMultiview(with channel: LiveTVChannel, adding extras: [LiveTVChannel] = []) {
        let next = LiveTVMultiviewModel()
        next.add(channel)
        multiview = next
        multiviewOpensTray = extras.isEmpty
        showsMultiview = true
        guard !extras.isEmpty else { return }
        // Sports' Watch all live: the other games join once each provider's
        // connection limit is known, so none goes over it.
        Task { @MainActor in
            await next.loadLimits()
            for extra in extras where next.refusal(for: extra) == nil { next.add(extra) }
        }
    }

    /// The player's Multiview button: its stream closes first (the TV keeps
    /// its mode), then its channel becomes the first picture.
    private func enterMultiview() {
        guard let model else { return }
        // Full screen from Multiview: back to its pictures, not a new set.
        if multiview != nil { return closePlayer() }
        let channel = model.channel
        model.stop(keepDisplayMode: true)
        self.model = nil
        startMultiview(with: channel)
    }

    private func playFromMultiview(_ channel: LiveTVChannel) {
        multiview?.suspend()
        model = makePlayer(for: channel)
        showsMultiview = false
    }

    /// Back in the player: to Multiview when it came from there.
    private func closePlayer() {
        guard let multiview else { return onClose(model?.channel) }
        model?.stop(keepDisplayMode: true)
        model = nil
        multiviewOpensTray = false
        showsMultiview = true
        multiview.resume()
    }

    /// Back in Multiview: the selected channel plays full screen.
    private func leaveMultiview(playing channel: LiveTVChannel?) {
        multiview?.end(keepDisplayMode: channel != nil)
        multiview = nil
        showsMultiview = false
        if let channel { model = makePlayer(for: channel) } else { onClose(nil) }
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
