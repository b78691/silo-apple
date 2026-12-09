#if os(tvOS)
import SwiftUI

/// The programme grid: time ruler, red now-line, and one row per channel.
///
/// Native focus graph (docs/tvos-focus.md): every programme is a real
/// button, rows sit in a lazy stack, and each row renders only the cells
/// near the visible time window (plus a lead on both sides, so the focus
/// engine can always reach the next cell). The track scrolls by layout as
/// focus moves, keeping the focused cell in view.
struct LiveTVEPGGrid: View {
    @Bindable var model: LiveTVGuideModel
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    /// True in grid mode: channel cells take focus (Left from the first
    /// column lands there and brings the sidebar back).
    var isActive: Bool
    /// Width of the whole grid (channel column + track).
    var width: CGFloat
    /// The menu that pressing and holding Select on a channel cell opens
    /// (programmes: the guide's own dialog, see `LiveTVSelectHoldCatcher`).
    var actions: (LiveTVChannel, LiveTVProgramme?) -> AnyView = { _, _ in AnyView(EmptyView()) }
    var onPlay: (LiveTVChannel, LiveTVProgramme?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias G = LiveTVTokens.Guide

    private var trackOffset: CGFloat { G.channelColumnWidth + G.trackGap }
    private var trackWidth: CGFloat { max(width - trackOffset, 0) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                ruler
                    .frame(height: G.rulerHeight)
                    .padding(.leading, trackOffset)
                rows
            }
            nowLine
        }
        .frame(width: width, alignment: .topLeading)
    }

    // MARK: Ruler

    private var ruler: some View {
        let layout = model.layout
        let scroll = model.scrollX
        return ZStack(alignment: .topLeading) {
            ForEach(layout.ticks(width: trackWidth, scroll: scroll)) { tick in
                HStack(spacing: 10) {
                    Capsule().fill(LiveTVTokens.Color.white(0.28)).frame(width: 2, height: 16)
                    Text(verbatim: LiveTVGuideFormat.clock(tick.date))
                        .font(.liveTV(19, .semibold))
                        .foregroundStyle(LiveTVTokens.Color.white(0.66))
                }
                .frame(height: G.rulerHeight)
                .alignmentGuide(.leading) { _ in -(tick.x - scroll) }
            }
            if model.dayOffset == 0 {
                let x = layout.x(for: model.now) - scroll
                if x >= 0 && x <= trackWidth {
                    Text(verbatim: LiveTVGuideFormat.clock(model.now))
                        .font(.liveTV(17, .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(LiveTVTokens.Color.live))
                        .shadow(color: .black.opacity(0.4), radius: 9, y: 6)
                        .fixedSize()
                        .alignmentGuide(.leading) { d in -(x - d.width / 2) }
                        .alignmentGuide(.top) { _ in -4 }
                        .zIndex(6)
                }
            }
        }
        .frame(width: trackWidth, height: G.rulerHeight, alignment: .topLeading)
        .mask(Rectangle().padding(.horizontal, -40).padding(.vertical, -10))
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: scroll)
    }

    // MARK: Now line

    @ViewBuilder
    private var nowLine: some View {
        if model.dayOffset == 0 {
            let x = model.layout.x(for: model.now) - model.scrollX
            if x >= 0 && x <= trackWidth {
                Rectangle()
                    .fill(LiveTVTokens.Color.live)
                    .frame(width: 2)
                    .shadow(color: LiveTVTokens.Color.live, radius: 6)
                    .padding(.top, 36)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.leading, trackOffset + x - 1)
                    .allowsHitTesting(false)
                    .zIndex(5)
                    .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: model.scrollX)
            }
        }
    }

    // MARK: Rows

    private var rows: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: G.rowGap) {
                ForEach(model.channels) { channel in
                    row(channel)
                        .onAppear { model.rowAppeared(channel) }
                }
            }
            .padding(.top, G.rowsTopGap)
            .padding(.bottom, G.bottomFadeHeight + 40)
        }
        .scrollClipDisabled()
        // Another group: the rows cross-fade (and start at the top) rather
        // than snapping; a sync's reload keeps the same rows and the scroll.
        .id(model.listRevision)
        .transition(.opacity)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(LiveTVTokens.fadeDuration), value: model.listRevision)
    }

    private func row(_ channel: LiveTVChannel) -> some View {
        HStack(spacing: G.trackGap) {
            channelCell(channel)
            track(channel)
        }
        .frame(height: G.rowHeight)
    }

    /// The channel keeps an archive and catch-up is on (Settings › Display ›
    /// Show catch-up badges hides the clock).
    static func showsCatchUp(_ channel: LiveTVChannel, settings: LiveTVSettings = .shared) -> Bool {
        channel.hasArchive && channel.archiveDays > 0 && settings.catchUpEnabled && settings.showCatchUpBadges
    }

    private func channelCell(_ channel: LiveTVChannel) -> some View {
        let isOn = isActive && model.heroChannel?.streamID == channel.streamID
        return Button {
            model.mode = .sidebar
            if let id = model.selectedCategoryID { model.requestFocus(.category(id)) }
        } label: {
            HStack(spacing: 14) {
                Text(verbatim: "\(channel.number)")
                    .font(.liveTV(18, .semibold).monospacedDigit())
                    .foregroundStyle(LiveTVTokens.Color.white(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 40, alignment: .leading)
                LiveTVChannelLogo(channel: channel)
                    // Catch-up: a clock on the logo's corner.
                    .overlay(alignment: .bottomTrailing) {
                        if Self.showsCatchUp(channel) {
                            LiveTVCatchUpClock().offset(x: 8, y: 6)
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(LiveTVChannelStyle.displayName(channel.name))
                        .font(.liveTV(21, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let quality = LiveTVChannelStyle.qualityBadge(channel.name) {
                        LiveTVChannelBadge(text: quality)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(width: G.channelColumnWidth, height: G.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: G.cellRadius, style: .continuous)
                    .fill(LiveTVTheme.shared.surface(isOn ? 0.13 : 0.05))
            )
            .animation(LiveTVTokens.ease(0.25), value: isOn)
        }
        .buttonStyle(LiveTVPassiveStyle())
        .contextMenu { actions(channel, nil) }
        .focused(focus, equals: .channel(channel.streamID))
        .disabled(!isActive)
        .accessibilityLabel(Text(verbatim: LiveTVText.showCategories(channel.name)))
    }

    private func track(_ channel: LiveTVChannel) -> some View {
        let layout = model.layout
        let scroll = model.scrollX
        // Cells overlapping the visible window, plus a lead either side.
        let from = layout.date(atX: scroll - 600)
        let to = layout.date(atX: scroll + trackWidth + 1_200)
        let programmes = model.programmes(for: channel).filter { $0.stop > from && $0.start < to }
        return ZStack(alignment: .topLeading) {
            if programmes.isEmpty {
                placeholderCell(channel, layout: layout, scroll: scroll)
            }
            ForEach(programmes, id: \.start) { programme in
                if let cell = layout.cell(start: programme.start, stop: programme.stop) {
                    programmeCell(channel, programme, cell: cell)
                        .alignmentGuide(.leading) { _ in -(cell.x - scroll) }
                }
            }
        }
        .frame(width: trackWidth, height: G.rowHeight, alignment: .topLeading)
        // Clip horizontally only, so a focused cell's lift isn't cut.
        .mask(Rectangle().padding(.vertical, -60))
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: scroll)
        // Listings arriving (a row coming into view, another day) fade in.
        .animation(reduceMotion ? nil : LiveTVTokens.crossfade, value: model.isLoaded(channel))
    }

    private func programmeCell(_ channel: LiveTVChannel, _ p: LiveTVProgramme, cell: LiveTVGuideLayout.Cell) -> some View {
        let status = model.status(of: p)
        let id = LiveTVGuideCellID(streamID: channel.streamID, start: p.start)
        return Button {
            onPlay(channel, p)
        } label: {
            LiveTVProgrammeCellLabel(
                title: p.title,
                time: cell.startsBeforeWindow
                    ? LiveTVText.started(LiveTVGuideFormat.clock(p.start)) + " – " + LiveTVGuideFormat.clock(p.stop)
                    : LiveTVGuideFormat.range(p.start, p.stop),
                continues: cell.startsBeforeWindow,
                progress: status == .live ? LiveTVGuideLayout.progress(start: p.start, stop: p.stop, now: model.now) : nil,
                isPast: status == .past,
                accent: LiveTVTheme.shared.genreBar(p.genre),
                reminded: status == .upcoming && LiveTVReminders.shared.isSet(
                    accountID: channel.accountID, streamID: channel.streamID, start: p.start)
            )
            .frame(width: cell.width, height: G.rowHeight, alignment: .topLeading)
        }
        .buttonStyle(LiveTVCellStyle(status: status, anchor: cell.startsBeforeWindow ? .leading : .center,
                                     genreFill: LiveTVTheme.shared.genreFill(p.genre, status: status)))
        // Press and hold Select: the guide opens the menu (LiveTVSelectHoldCatcher).
        .focused(focus, equals: .cell(id))
        .accessibilityLabel(Text(verbatim: "\(channel.name), \(p.title), \(LiveTVGuideFormat.range(p.start, p.stop))"))
    }

    /// A row with no listings still needs a focus target so Up/Down passes
    /// through it.
    private func placeholderCell(_ channel: LiveTVChannel, layout: LiveTVGuideLayout, scroll: CGFloat) -> some View {
        let id = LiveTVGuideCellID(streamID: channel.streamID, start: layout.origin)
        return Button {
            onPlay(channel, nil)
        } label: {
            LiveTVProgrammeCellLabel(
                title: model.isLoaded(channel) ? LiveTVChannelStyle.displayName(channel.name) : "",
                time: model.isLoaded(channel) ? LiveTVText.noListings : "",
                continues: false, progress: nil, isPast: false
            )
            .frame(width: max(trackWidth - 8, 200), height: G.rowHeight, alignment: .topLeading)
        }
        .buttonStyle(LiveTVCellStyle(status: .upcoming))
        .focused(focus, equals: .cell(id))
    }
}

/// The text inside a programme cell.
struct LiveTVProgrammeCellLabel: View {
    var title: String
    var time: String
    var continues: Bool
    var progress: Double?
    var isPast: Bool
    /// The genre's colour, drawn as a thin bar on the leading edge.
    var accent: Color? = nil
    /// A reminder is set for this (upcoming) programme.
    var reminded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if continues {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                }
                Text(title).font(.liveTV(21, .semibold)).lineLimit(1)
                if reminded {
                    Image(systemName: "bell.fill").font(.system(size: 13, weight: .bold)).opacity(0.8)
                }
            }
            Text(time)
                .font(.liveTV(16))
                .opacity(0.62)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.top, 15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            if let progress {
                LiveTVCellProgress(fraction: progress)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 11)
            }
        }
        .overlay(alignment: .leading) {
            if let accent {
                Capsule()
                    .fill(accent.opacity(isPast ? 0.45 : 0.9))
                    .frame(width: 4)
                    .padding(.vertical, 14)
                    .padding(.leading, 6)
            }
        }
    }
}

/// The inset progress bar of an airing cell; dark on a focused (white) cell.
struct LiveTVCellProgress: View {
    var fraction: Double
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        LiveTVProgressBar(
            fraction: fraction, height: 4,
            track: isFocused ? Color.black.opacity(0.12) : LiveTVTokens.Color.white(0.18),
            fill: isFocused ? Color.liveTVSelectionText : .white
        )
    }
}

/// Programme cell: past 3.5% fill with 55% text, live 11%, upcoming 6%;
/// focused white with dark text, scale 1.045 and a soft lift.
struct LiveTVCellStyle: ButtonStyle {
    var status: LiveTVGuideLayout.Status
    /// Where the focus lift grows from: the leading edge for a programme that
    /// started before the window, so it never grows past the guide's edge.
    var anchor: UnitPoint = .center
    /// The genre's fill when programme colours tint whole cells.
    var genreFill: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, status: status, anchor: anchor, genreFill: genreFill)
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let status: LiveTVGuideLayout.Status
        let anchor: UnitPoint
        let genreFill: Color?
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                .clipShape(shape) // text and progress bar stay inside the cell
                .background(
                    shape.liveTVSelectionFill(fill, focused: isFocused, shadowOpacity: LiveTVTokens.Focus.shadowOpacity,
                                              radius: LiveTVTokens.Focus.shadowRadius, y: LiveTVTokens.Focus.shadowY)
                )
                .scaleEffect(isFocused ? LiveTVTokens.Focus.cellScale : 1, anchor: anchor)
                .zIndex(isFocused ? 4 : 0)
                .animation(reduceMotion ? nil : LiveTVTokens.focusSpring, value: isFocused)
        }

        private var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: LiveTVTokens.Guide.cellRadius, style: .continuous)
        }

        /// Unfocused (focused, the selection draws).
        private var fill: Color {
            if let genreFill { return genreFill }
            let theme = LiveTVTheme.shared
            switch status {
            case .past: return theme.surface(0.035)
            case .live: return theme.surface(0.11)
            case .upcoming: return theme.surface(0.06)
            }
        }

        private var foreground: Color {
            if isFocused { return .liveTVSelectionText }
            return status == .past ? LiveTVTokens.Color.white(0.55) : .white
        }
    }
}

/// A focus target that draws nothing extra when focused (the channel cell:
/// focus there only hands the user back to the sidebar).
struct LiveTVPassiveStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
#endif
