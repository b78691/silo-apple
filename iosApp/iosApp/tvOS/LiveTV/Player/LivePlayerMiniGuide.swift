#if os(tvOS)
import SwiftUI

/// The mini guide: the channels of the group being watched in a panel down
/// the right side, over the picture, each with what's on now. Opened from
/// full screen with Left or Right (Settings › Playback › Left and Right).
/// Focus starts on the playing channel; Select changes channel; Back or
/// Left closes it. Also opened from the problem card, with the failed
/// channel's category.
struct LivePlayerMiniGuide: View {
    @Bindable var model: LivePlayerModel
    /// Shown instead of the channels Up and Down go through.
    var category: IPTVCategoryChannels?
    var onPick: (IPTVChannel) -> Void
    var onClose: () -> Void

    @FocusState private var focus: String?
    /// What's on now, by "account#guideKey" (read once as the panel opens).
    @State private var onNow: [String: LiveTVProgramme] = [:]

    static let width: CGFloat = 660
    static let rowHeight: CGFloat = 88

    /// A row's id: two accounts can both have a stream 1234.
    static func key(_ channel: IPTVChannel) -> String { "\(channel.accountID)#\(channel.streamID)" }

    private var channels: [IPTVChannel] {
        // Each channel once, by account and stream: a lazy stack with two
        // rows of the same id can crash while it scrolls quickly.
        var seen = Set<String>()
        return (category?.channels ?? (model.lineup.isEmpty ? [model.channel] : model.lineup))
            .filter { seen.insert(Self.key($0)).inserted }
    }

    var body: some View {
        let channels = channels
        VStack(alignment: .leading, spacing: 12) {
            Text(category?.name ?? LiveTVText.string("livetv.miniGuide.title", "CHANNELS"))
                .font(.liveTV(14, .bold)).tracking(1.8).opacity(0.72)
                .lineLimit(1)
                .padding(.leading, 18)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(channels, id: \.miniGuideID) { channel in
                            row(channel).id(Self.key(channel))
                        }
                    }
                    .padding(.vertical, 12)
                }
                .scrollClipDisabled()
                .onAppear {
                    LiveTVCrashRecorder.note("mini guide open (\(channels.count) channels)")
                    // The playing channel may be hidden from the list.
                    let playing = Self.key(model.channel)
                    guard let start = channels.contains(where: { Self.key($0) == playing }) ? playing
                        : channels.first.map({ Self.key($0) }) else { return }
                    proxy.scrollTo(start, anchor: .center)
                    focus = start
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .frame(width: Self.width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            Rectangle().fill(.ultraThinMaterial)
            Rectangle().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.78))
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(LiveTVTokens.Color.white(0.1)).frame(width: 0.5)
        }
        .shadow(color: .black.opacity(0.5), radius: 40, x: -20)
        .focusSection()
        .onExitCommand(perform: onClose)
        // Left goes back out (the panel is on the right; nothing is left of it).
        .onMoveCommand { direction in
            if direction == .left { onClose() }
        }
        .task(id: channels.map(\.streamID)) { await loadOnNow(channels) }
    }

    private func row(_ channel: IPTVChannel) -> some View {
        let isPlaying = channel.streamID == model.channel.streamID && channel.accountID == model.channel.accountID
        let programme = onNow["\(channel.accountID)#\(channel.guideKey)"]
        return Button {
            if isPlaying { onClose() } else { onPick(channel) }
        } label: {
            HStack(spacing: 16) {
                Text(verbatim: "\(channel.number)")
                    .font(.liveTV(18, .semibold).monospacedDigit())
                    .opacity(0.55)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 48, alignment: .leading)
                LiveTVChannelLogo(channel: channel, side: 56)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        Text(LiveTVChannelStyle.displayName(channel.name))
                            .font(.liveTV(21, .semibold))
                            .lineLimit(1)
                        if isPlaying {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .opacity(0.8)
                        }
                    }
                    if let programme {
                        Text(programme.title)
                            .font(.liveTV(17))
                            .opacity(0.7)
                            .lineLimit(1)
                        // Moves on with the clock, without redrawing the list.
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            LiveTVProgressBar(
                                fraction: LiveTVGuideLayout.progress(start: programme.start, stop: programme.stop,
                                                                     now: context.date),
                                height: 4, track: LiveTVTokens.Color.white(0.2)
                            )
                            .frame(width: 200)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.rowHeight)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.02, selected: isPlaying, themed: false))
        .focused($focus, equals: Self.key(channel))
        .accessibilityLabel(Text(verbatim: [LiveTVChannelStyle.displayName(channel.name), programme?.title]
            .compactMap { $0 }.joined(separator: ", ")))
    }

    /// One query per account for what's on now on every channel listed.
    private func loadOnNow(_ channels: [IPTVChannel]) async {
        let now = Date()
        var found: [String: LiveTVProgramme] = [:]
        for (account, group) in Dictionary(grouping: channels, by: \.accountID) {
            guard let result = try? await IPTVStore.shared.programmes(
                accountID: account, channelKeys: group.map(\.guideKey),
                from: now, to: now.addingTimeInterval(1)
            ) else { continue }
            for (key, programmes) in result {
                if let current = programmes.first(where: { $0.start <= now && $0.stop > now }) {
                    found["\(account)#\(key)"] = current
                }
            }
        }
        guard !Task.isCancelled else { return }
        onNow = found
    }
}

private extension IPTVChannel {
    var miniGuideID: String { LivePlayerMiniGuide.key(self) }
}
#endif
