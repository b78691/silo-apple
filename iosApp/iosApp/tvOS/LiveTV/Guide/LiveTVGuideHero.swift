#if os(tvOS)
import AetherEngine
import SwiftUI

/// The guide's top half: the focused programme (status, title, times,
/// format badges, description, actions) and the preview tile on the right.
///
/// It describes `model.shownHero`, which waits for focus to settle while
/// presses come fast; the action buttons always act on the programme with
/// focus now.
struct LiveTVGuideHero: View {
    @Bindable var model: LiveTVGuideModel
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    /// The live picture for the tile (nil: artwork only).
    var livePreview: LiveTVGuidePreview? = nil
    var onWatch: (LiveTVChannel, LiveTVProgramme?, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias G = LiveTVTokens.Guide

    var body: some View {
        HStack(alignment: .top, spacing: G.heroGap) {
            details
                .frame(maxWidth: .infinity, alignment: .leading)
            preview
        }
        .frame(height: G.heroHeight)
        // Moving over the grid cross-fades the text instead of snapping it.
        // (The action buttons are drawn by the guide, outside this view, so
        // their focus is untouched.)
        .contentTransition(.opacity)
        .animation(reduceMotion ? nil : LiveTVTokens.crossfade, value: heroKey)
    }

    /// Changes whenever the hero describes another programme.
    private var heroKey: String {
        let hero = model.shownHero
        return "\(hero.channel?.streamID ?? -1)#\(hero.programme?.start.timeIntervalSince1970 ?? 0)"
    }

    // MARK: Left column

    private var status: LiveTVGuideLayout.Status? {
        model.shownHero.programme.map { model.status(of: $0) }
    }

    @ViewBuilder
    private var details: some View {
        let channel = model.shownHero.channel
        let programme = model.shownHero.programme
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                if let status {
                    LiveTVStatusPill(kind: status == .live ? .live : status == .upcoming ? .upNext : .catchUp)
                }
                // A live broadcast on now is already "LIVE" in the pill.
                if let programme, !programme.flags.subtracting(status == .live ? .live : []).isEmpty {
                    LiveTVProgrammeBadges(flags: programme.flags, hidesLive: status == .live,
                                          fontSize: 13, height: 24, spacing: 6)
                }
                if let channel {
                    Text(verbatim: "\(channel.number) · \(channel.name)")
                        .font(.liveTV(20, .medium))
                        .foregroundStyle(LiveTVTokens.Color.white(0.72))
                        .lineLimit(1)
                }
                Spacer(minLength: 16)
                LiveTVGuideClock()
            }
            .frame(height: 32)

            Text(programme?.displayTitle ?? channel.map { LiveTVChannelStyle.displayName($0.name) } ?? "")
                .font(.liveTV(56, .bold))
                .tracking(-1.2)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.white)
                .padding(.top, 16)
                .frame(height: 59 + 16, alignment: .bottom)

            meta(programme: programme, channel: channel)
                .padding(.top, 14)

            Text(programme?.description ?? LiveTVText.noDescription)
                .font(.liveTV(22))
                .lineSpacing(5.5)
                .foregroundStyle(LiveTVTokens.Color.white(0.74))
                .lineLimit(2)
                .frame(maxWidth: 940, alignment: .topLeading)
                .frame(height: 64, alignment: .topLeading)
                .padding(.top, 16)

            Spacer(minLength: 0)
            // The action row is drawn by LiveTVGuideView as a full-width layer.
            Color.clear.frame(height: 64)
        }
    }

    @ViewBuilder
    private func meta(programme: LiveTVProgramme?, channel: LiveTVChannel?) -> some View {
        HStack(spacing: 16) {
            if let programme {
                Text(verbatim: "\(LiveTVGuideFormat.range(programme.start, programme.stop)) · \(LiveTVGuideFormat.duration(programme.duration))")
                    .foregroundStyle(LiveTVTokens.Color.white(0.72))
                if status == .live {
                    LiveTVProgressBar(
                        fraction: LiveTVGuideLayout.progress(start: programme.start, stop: programme.stop, now: model.now),
                        height: 6, track: LiveTVTokens.Color.white(0.2)
                    )
                    .frame(width: 220)
                }
                Text(statusLine(programme))
                    .fontWeight(.medium)
                    .foregroundStyle(.white)
            }
            if let channel {
                let format = model.source.lastFormat(of: channel)
                if let video = format.video { LiveTVOutlineBadge(text: video) }
                if let audio = format.audio { LiveTVOutlineBadge(text: audio) }
            }
        }
        .font(.liveTV(22))
        .lineLimit(1)
        .frame(height: 32)
    }

    private func statusLine(_ p: LiveTVProgramme) -> String {
        switch model.status(of: p) {
        case .live: return LiveTVText.left(LiveTVGuideFormat.duration(p.stop.timeIntervalSince(model.now)))
        case .upcoming: return LiveTVText.startsIn(LiveTVGuideFormat.duration(p.start.timeIntervalSince(model.now)))
        case .past: return LiveTVText.ended(LiveTVGuideFormat.clock(p.stop))
        }
    }

    @ViewBuilder
    func actions(channel: LiveTVChannel?, programme: LiveTVProgramme?, onMore: @escaping () -> Void) -> some View {
        let status = programme.map { model.status(of: $0) } ?? .live
        let catchUp = channel.map {
            LiveTVPlaybackRequest.catchUpAvailable(channel: $0, programme: programme, now: model.now)
        } ?? false
        // An ended programme plays from its start when the archive has it;
        // otherwise (and for upcoming ones) the button plays the channel live.
        let playsFromStart = status == .past && catchUp
        // An upcoming programme: the button sets a reminder instead.
        let reminds = status == .upcoming && channel != nil && programme != nil
        let reminded = reminds && channel.flatMap { c in programme.map { p in
            LiveTVReminders.shared.isSet(accountID: c.accountID, streamID: c.streamID, start: p.start)
        } } == true
        HStack(spacing: 14) {
            Button {
                guard let channel else { return }
                if reminds, let programme {
                    LiveTVReminders.shared.toggle(channel: channel, programme: programme)
                } else {
                    onWatch(channel, programme, playsFromStart)
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: reminds ? (reminded ? "bell.fill" : "bell") : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                    Text(reminds
                         ? (reminded ? LiveTVText.string("livetv.action.reminderSet", "Reminder Set")
                            : LiveTVText.string("livetv.action.remindMe", "Remind Me"))
                         : (playsFromStart ? LiveTVText.playFromStart : LiveTVText.watchLive))
                        .font(.liveTV(24, .semibold))
                        .contentTransition(.opacity)
                }
                .padding(.horizontal, 34)
                .frame(height: 64)
            }
            .buttonStyle(LiveTVPrimaryStyle())
            .focused(focus, equals: .hero("primary"))

            if status == .live, catchUp {
                Button {
                    if let channel { onWatch(channel, programme, true) }
                } label: {
                    LiveTVPillLabel(systemImage: "arrow.counterclockwise", title: LiveTVText.startOver, height: 64,
                                    font: .liveTV(24, .medium), horizontalPadding: 30, iconSize: 24)
                }
                .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                .focused(focus, equals: .hero("startOver"))
            }

            Button {
                if let channel { model.toggleFavourite(channel) }
            } label: {
                LiveTVRoundIcon(systemImage: channel.map { model.isFavourite($0) } == true ? "star.fill" : "star")
            }
            .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
            .focused(focus, equals: .hero("favourite"))
            .accessibilityLabel(LiveTVText.favouriteChannel)

            Button(action: onMore) {
                LiveTVRoundIcon(systemImage: "ellipsis")
            }
            .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
            .focused(focus, equals: .hero("more"))
            .accessibilityLabel(LiveTVText.more)
            Spacer(minLength: 0)
        }
    }

    /// The action row on its own, for the guide to place as a full-width
    /// focus section (see `LiveTVGuideView.heroActions`).
    func actionsRow(onMore: @escaping () -> Void) -> some View {
        actions(channel: model.heroChannel, programme: model.heroProgramme, onMore: onMore)
    }

    // MARK: Preview tile

    @ViewBuilder
    private var preview: some View {
        let channel = model.shownHero.channel
        let now = channel.flatMap { model.liveProgramme(on: $0) }
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [channel.map(LiveTVChannelStyle.tint(for:)) ?? .gray, Color(liveTVHex: "#0b1016")],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .animation(LiveTVTokens.ease(LiveTVTokens.glowDuration), value: channel?.streamID)

            if let channel {
                Text(LiveTVChannelStyle.mono(for: channel))
                    .font(.liveTV(110, .heavy))
                    .tracking(-3)
                    .foregroundStyle(LiveTVTokens.Color.white(0.12))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Mounted while the preview has an engine; shown once the
            // channel under focus has its first frame.
            if let livePreview {
                LiveTVGuidePreviewPicture(preview: livePreview, streamID: channel?.streamID)
            }

            HStack {
                LiveTVStatusPill(kind: .live, height: 30, fontSize: 15, dotSize: 7)
                Spacer()
                if let channel {
                    Text(LiveTVText.channelNumber(channel.number))
                        .font(.liveTV(15, .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.45)))
                }
            }
            .padding(18)

            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                if let channel {
                    Text(LiveTVText.nowOn(LiveTVChannelStyle.displayName(channel.name).uppercased()))
                        .font(.liveTV(15, .semibold))
                        .tracking(1.6)
                        .foregroundStyle(LiveTVTokens.Color.white(0.7))
                }
                Text(now?.displayTitle ?? "")
                    .font(.liveTV(24, .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.top, 4)
                LiveTVProgressBar(
                    fraction: now.map { LiveTVGuideLayout.progress(start: $0.start, stop: $0.stop, now: model.now) } ?? 0,
                    height: 4, track: LiveTVTokens.Color.white(0.22)
                )
                .padding(.top, 12)
            }
            .padding(.horizontal, 22)
            .padding(.top, 50)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 150)
            }
        }
        .frame(width: G.previewSize.width, height: G.previewSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
        // The shadow comes from a plain shape behind the tile, not from the
        // live picture (which would redraw it every frame).
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black)
                .shadow(color: .black.opacity(0.45), radius: 30, y: 30)
        )
    }
}

/// The preview tile's live picture: mounted while the preview has an
/// engine, shown once the channel under focus has its first frame.
struct LiveTVGuidePreviewPicture: View {
    let preview: LiveTVGuidePreview
    let streamID: Int?

    var body: some View {
        if let engine = preview.engine {
            let showing = streamID != nil && preview.playingStreamID == streamID
            AetherPlayerSurface(engine: engine)
                .frame(width: LiveTVTokens.Guide.previewSize.width, height: LiveTVTokens.Guide.previewSize.height)
                .opacity(showing ? 1 : 0)
                .animation(LiveTVTokens.crossfade, value: showing)
                .allowsHitTesting(false)
        }
    }
}

/// The time now, 24-hour, at the top of the guide. Redraws on the minute by
/// itself, so the guide around it isn't redrawn for it.
struct LiveTVGuideClock: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(verbatim: LiveTVGuideFormat.clock(context.date))
                .font(.liveTV(26, .semibold).monospacedDigit())
                .foregroundStyle(LiveTVTokens.Color.white(0.9))
                .padding(.horizontal, 8)
                .accessibilityLabel(Text(context.date, style: .time))
        }
    }
}

/// The primary button (Watch Live). Always in the selection's colours (white
/// by default); focused it scales and lifts further.
struct LiveTVPrimaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration)
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(Color.liveTVSelectionText)
                .background(Capsule().fill(LiveTVTheme.shared.selection.fill))
                .scaleEffect(isFocused ? LiveTVTokens.Focus.rowScale : 1)
                .shadow(color: .black.opacity(isFocused ? 0.55 : 0.35), radius: isFocused ? 24 : 15,
                        y: isFocused ? 22 : 10)
                .animation(LiveTVTokens.focusSpring, value: isFocused)
        }
    }
}
#endif
