#if os(tvOS)
import AetherEngine
import SwiftUI

/// The player's speaker button: the stream's audio tracks in a small panel
/// on the right, the playing one ticked. Select switches to a track and
/// closes the panel; Back closes it as it is. The same choices as the
/// Playback Menu's Audio section, one press away.
///
/// The panel is as big as its tracks (`LivePlayerAudioLayout`).
struct LivePlayerAudioPanel: View {
    @Bindable var model: LivePlayerModel
    var onClose: () -> Void

    @FocusState private var focus: Int?

    var body: some View {
        let tracks = model.engine?.audioTracks ?? []
        let active = model.engine?.activeAudioTrackIndex
        VStack(alignment: .leading, spacing: 14) {
            Text(LiveTVText.string("livetv.menu.audio", "AUDIO"))
                .font(.liveTV(14, .bold)).tracking(1.8).opacity(0.72)
                .padding(.leading, 18)
            if tracks.isEmpty {
                Text(LiveTVText.string("livetv.menu.noAudio", "Default track"))
                    .font(.liveTV(20)).opacity(0.75)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
            } else if tracks.count <= LivePlayerAudioLayout.maxVisibleRows {
                trackList(tracks, active: active)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    trackList(tracks, active: active)
                        .padding(.vertical, 8)
                }
                .scrollClipDisabled()
                .frame(height: LivePlayerAudioLayout.listHeight(rows: tracks.count) + 16)
                .padding(.vertical, -8)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        // Its own size, not the screen's: no empty space below the tracks.
        .frame(minWidth: LivePlayerAudioLayout.minWidth, maxWidth: LivePlayerAudioLayout.maxWidth, alignment: .leading)
        .fixedSize()
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.74))
        }
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.5), radius: 40, y: 40)
        .focusSection()
        .onExitCommand(perform: onClose)
        .onAppear { focus = active ?? tracks.first?.id }
    }

    private func trackList(_ tracks: [TrackInfo], active: Int?) -> some View {
        VStack(spacing: LivePlayerAudioLayout.rowSpacing) {
            ForEach(tracks, id: \.id) { track in
                Button {
                    if track.id != active { model.pickAudio(track) }
                    onClose()
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .bold))
                            .opacity(track.id == active ? 1 : 0)
                            .frame(width: 22)
                        Text(LivePlaybackMenu.audioLabel(track)).font(.liveTV(22, .medium)).lineLimit(1)
                        Spacer(minLength: 24)
                        if let language = track.language {
                            Text(language.uppercased()).font(.liveTV(17)).opacity(0.6)
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: LivePlayerAudioLayout.rowHeight)
                }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false, themed: false))
                .focused($focus, equals: track.id)
            }
        }
    }
}

/// The audio panel's size: as tall as its rows up to `maxVisibleRows` (then
/// the list scrolls, half a row showing below), and as wide as the longest
/// track name, between `minWidth` and `maxWidth`.
enum LivePlayerAudioLayout {
    static let rowHeight: CGFloat = 64
    static let rowSpacing: CGFloat = 6
    static let maxVisibleRows = 7
    static let minWidth: CGFloat = 340
    static let maxWidth: CGFloat = 520

    /// The track list's height: every row up to `maxVisibleRows`, then
    /// that many and half of the next, so it's clear the list goes on.
    static func listHeight(rows: Int) -> CGFloat {
        let shown = min(rows, maxVisibleRows)
        let base = CGFloat(shown) * rowHeight + CGFloat(max(shown - 1, 0)) * rowSpacing
        return rows > maxVisibleRows ? base + rowSpacing + rowHeight / 2 : base
    }
}
#endif
