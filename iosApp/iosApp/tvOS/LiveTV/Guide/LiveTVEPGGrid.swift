#if os(tvOS)
import SwiftUI

/// The programme grid: time ruler, red now-line, and one row per channel.
///
/// The now-line is drawn by each row, behind its programmes, plus a short
/// stem under the ruler's time: it scrolls with the cells in the same
/// animation (as one line over the whole grid it moved on its own and lagged
/// or overshot them), it stops where the rows stop (it ran through "No
/// favourites yet" and down empty space), and a focused programme covers it
/// rather than having it cut through its title.
///
/// Native focus graph (docs/tvos-focus.md): every programme is a real
/// button, rows sit in a lazy stack, and each row renders only the cells
/// near the visible time window (plus a lead on both sides, so the focus
/// engine can always reach the next cell). The track scrolls by layout as
/// focus moves, keeping the focused cell in view.
///
/// The ruler and each row's track are laid out in timeline coordinates (x = 0
/// is `layout.origin`) and moved as one piece: a `geometryGroup` whose
/// leading padding is the scroll. Placed relative to the scroll instead, every
/// programme's text, fill and bar animated its own frame on each press, some
/// hundreds of them at once, and a programme added mid-scroll appeared where
/// it would end up while its neighbours were still moving.
///
/// Redraws are kept to what changed. The grid is `Equatable` on its inputs
/// (the guide redraws on every focus move; the grid then only redraws for
/// what it reads itself: the scroll, the day, the clock, the rows). Each row
/// is its own `Equatable` view that reads only its own listings and hero
/// flag, so a move up or down redraws the two rows whose highlight changes,
/// and a batch of listings landing redraws just those rows. Each programme is
/// `Equatable` too (LiveTVGuideCell): a sideways scroll redraws only the ones
/// cut by the track's edges. Clipping is a
/// plain rectangle clip, not a mask (a mask is an offscreen pass per row on
/// every frame, which over live video in the player's overlay is every
/// frame of the video).
struct LiveTVEPGGrid: View, Equatable {
    let model: LiveTVGuideModel
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    /// True in grid mode: channel cells take focus (Left from the first
    /// column lands there and brings the sidebar back).
    var isActive: Bool
    /// Width of the whole grid (channel column + track).
    var width: CGFloat
    var onPlay: (LiveTVChannel, LiveTVProgramme?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias G = LiveTVTokens.Guide

    /// Matches the rows' scroll (LiveTVGuideRow.scrollAnimation).
    private var scrollAnimation: Animation? {
        reduceMotion ? nil : LiveTVTokens.guideScroll(model.scrollPace)
    }

    /// The closures and the focus binding don't change what is drawn.
    static func == (a: Self, b: Self) -> Bool {
        a.model === b.model && a.isActive == b.isActive && a.width == b.width
    }

    /// How far left of the visible track a cell kept off screen (for Left)
    /// may start.
    nonisolated static let offscreenLead: CGFloat = 1_600
    /// How far past each side of the visible track cells and ruler times are
    /// drawn, so a scroll slides them in rather than popping them in.
    nonisolated static let drawLead: CGFloat = 1_200

    /// The part of a cell that is on screen, as the cell's frame: a programme
    /// running off either edge is drawn (and offered to the focus engine)
    /// from the track's edge, so Up/Down picks the programme under what can
    /// be seen, never one hours off screen because a long programme's full
    /// width reached it. Cells wholly off screen keep their real place, so
    /// Left/Right can still reach the next one, but never start further left
    /// than `offscreenLead`.
    nonisolated static func onScreen(_ cell: LiveTVGuideLayout.Cell, scroll: CGFloat, trackWidth: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let end = cell.x + cell.width
        let left = scroll, right = scroll + trackWidth
        guard end > left, cell.x < right else {
            let x = max(cell.x, scroll - offscreenLead)
            return (x, max(end - x, 1))
        }
        let x = max(cell.x, left)
        return (x, max(min(end, right) - x, 1))
    }

    private var trackOffset: CGFloat { G.channelColumnWidth + G.trackGap }
    private var trackWidth: CGFloat { max(width - trackOffset, 0) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                // Another day: the times cross-fade (LiveTVGuideModel.trackJump).
                ZStack(alignment: .topLeading) {
                    ruler.id(model.trackJump).transition(.opacity)
                }
                .animation(reduceMotion ? nil : LiveTVTokens.crossfade, value: model.trackJump)
                .frame(height: G.rulerHeight)
                .padding(.leading, trackOffset)
                .zIndex(1)
                rows
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    // MARK: Ruler

    private var ruler: some View {
        let layout = model.layout
        let scroll = model.scrollX
        return ZStack(alignment: .topLeading) {
            // Pins the stack's left edge to the timeline's start. A stack
            // lines up by its leftmost child, so without it the first time
            // drawn would decide where the ruler starts.
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            // Times either side of the visible ruler too, so as the track
            // scrolls they slide in and out under the clip with the cells
            // (only the visible ones popped in and faded out where they
            // stood). Same lead as the rows' cells.
            ForEach(layout.ticks(width: trackWidth + 2 * Self.drawLead, scroll: max(scroll - Self.drawLead, 0))) { tick in
                HStack(spacing: 10) {
                    Capsule().fill(LiveTVTokens.Color.white(0.28)).frame(width: 2, height: 16)
                    Text(verbatim: LiveTVGuideFormat.clock(tick.date))
                        .font(.liveTV(18, .semibold))
                        .foregroundStyle(LiveTVTokens.Color.white(0.66))
                }
                .frame(height: G.rulerHeight)
                // Fades as it slides off the left edge, rather than showing
                // over the channel column in the clip's 40 pt margin.
                .opacity(tick.x < scroll - 1 ? 0 : 1)
                .alignmentGuide(.leading) { _ in -tick.x }
            }
            if model.dayOffset == 0 {
                let x = layout.x(for: model.now)
                if x >= scroll && x <= scroll + trackWidth {
                    // The stem from the time down to the first row.
                    Rectangle()
                        .fill(LiveTVTokens.Color.live)
                        .frame(width: LiveTVGuideRow.nowLineWidth, height: G.rulerHeight - 20 + G.rowsTopGap)
                        .alignmentGuide(.leading) { _ in -(x - LiveTVGuideRow.nowLineWidth / 2) }
                        .alignmentGuide(.top) { _ in -20 }
                    Text(verbatim: LiveTVGuideFormat.clock(model.now))
                        .font(.liveTV(17, .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(LiveTVTokens.Color.live)
                            .shadow(color: .black.opacity(0.4), radius: 9, y: 6))
                        .fixedSize()
                        .alignmentGuide(.leading) { d in -(x - d.width / 2) }
                        .alignmentGuide(.top) { _ in -4 }
                        .zIndex(6)
                }
            }
        }
        // The whole ruler slides as one piece (see LiveTVEPGGrid).
        .geometryGroup()
        .padding(.leading, -scroll)
        // See the rows' track: the frame must line up the edge, not the times.
        .alignmentGuide(.leading) { _ in 0 }
        .frame(width: trackWidth, height: G.rulerHeight, alignment: .topLeading)
        // A rectangle clip 40 pt wider and 14 pt taller than the ruler.
        .padding(.horizontal, 40).padding(.vertical, 14)
        .clipped()
        .padding(.horizontal, -40).padding(.vertical, -14)
        .animation(scrollAnimation, value: scroll)
    }

    // MARK: Rows

    private var rows: some View {
        // Read once per grid redraw, not per row (two UserDefaults reads).
        let settings = LiveTVSettings.shared
        let showsCatchUpClock = settings.catchUpEnabled && settings.showCatchUpBadges
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: G.rowGap) {
                    ForEach(model.channels) { channel in
                        LiveTVGuideRow(model: model, channel: channel, focus: focus, isActive: isActive,
                                       trackWidth: trackWidth, showsCatchUpClock: showsCatchUpClock, onPlay: onPlay)
                            .equatable()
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
            // Back from the player: the row of the channel that was playing
            // is drawn (a lazy row far down isn't) and in view, so focus can
            // land on it.
            .onChange(of: model.rowScrollRequest) { _, request in
                guard let request else { return }
                proxy.scrollTo(request.streamID, anchor: .center)
            }
        }
    }

    /// The channel keeps an archive and catch-up is on (Settings › Display ›
    /// Show catch-up badges hides the clock).
    static func showsCatchUp(_ channel: LiveTVChannel, settings: LiveTVSettings = .shared) -> Bool {
        channel.hasArchive && channel.archiveDays > 0 && settings.catchUpEnabled && settings.showCatchUpBadges
    }
}

/// One channel's row: its channel cell and its programmes. Redraws when its
/// own listings or highlight change, when the track scrolls, the day
/// changes or the clock ticks; not when another row changes.
struct LiveTVGuideRow: View, Equatable {
    let model: LiveTVGuideModel
    let channel: LiveTVChannel
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    let isActive: Bool
    let trackWidth: CGFloat
    /// Catch-up is on and its badges show (read once by the grid).
    let showsCatchUpClock: Bool
    var onPlay: (LiveTVChannel, LiveTVProgramme?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias G = LiveTVTokens.Guide
    static let nowLineWidth: CGFloat = 3

    /// The track follows focus: briskly while focus moves quickly, so the
    /// selector never runs off the screen ahead of it.
    private var scrollAnimation: Animation? {
        reduceMotion ? nil : LiveTVTokens.guideScroll(model.scrollPace)
    }

    static func == (a: Self, b: Self) -> Bool {
        a.model === b.model && a.channel == b.channel && a.isActive == b.isActive
            && a.trackWidth == b.trackWidth && a.showsCatchUpClock == b.showsCatchUpClock
    }

    var body: some View {
        HStack(spacing: G.trackGap) {
            channelCell
            // Another day: the programmes cross-fade (LiveTVGuideModel.trackJump).
            ZStack(alignment: .topLeading) {
                track.id(model.trackJump).transition(.opacity)
            }
            .animation(reduceMotion ? nil : LiveTVTokens.crossfade, value: model.trackJump)
        }
        .frame(height: G.rowHeight)
    }

    private var channelCell: some View {
        let isOn = isActive && model.isHeroRow(channel)
        return Button {
            // Letting go of a held Select opens the channel's card, not the groups.
            guard !LiveTVSelectHoldCatcher.justHeld() else { return }
            model.showSidebar()
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: "\(channel.number)")
                    .font(.liveTV(17, .semibold).monospacedDigit())
                    .foregroundStyle(LiveTVTokens.Color.white(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 40, alignment: .leading)
                LiveTVChannelLogo(channel: channel)
                    // Catch-up: a clock on the logo's corner.
                    .overlay(alignment: .bottomTrailing) {
                        if showsCatchUpClock, channel.hasArchive, channel.archiveDays > 0 {
                            LiveTVCatchUpClock().offset(x: 8, y: 6)
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    // Scrolls on the row with focus (focus is on its programmes).
                    LiveTVScrollingText(text: LiveTVChannelStyle.displayName(channel.name),
                                        font: .liveTV(19, .semibold), isActive: isOn)
                        .foregroundStyle(.white)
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
            .animation(reduceMotion ? nil : LiveTVTokens.ease(0.25), value: isOn)
        }
        .buttonStyle(LiveTVPassiveStyle())
        .focused(focus, equals: .channel(channel.streamID))
        .disabled(!isActive)
        .accessibilityLabel(Text(verbatim: LiveTVText.showCategories(channel.name)))
    }

    private var track: some View {
        let layout = model.layout
        let scroll = model.scrollX
        let now = model.now
        let loaded = model.isLoaded(channel)
        // Cells overlapping the visible window, plus a lead either side.
        let from = layout.date(atX: scroll - LiveTVEPGGrid.drawLead)
        let to = layout.date(atX: scroll + trackWidth + LiveTVEPGGrid.drawLead)
        let programmes = model.programmes(for: channel).filter { $0.stop > from && $0.start < to }
        let nowX = layout.x(for: now)
        // Everything in the stack is placed in timeline coordinates (x = 0 is
        // the layout's origin); the stack is then moved by the scroll.
        return ZStack(alignment: .topLeading) {
            // Pins the stack's left edge to the timeline's start. A stack
            // lines up by its leftmost child: without this, the furthest-left
            // programme drawn decided where the row started, and rows sat to
            // the right of the ruler.
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            // This row's piece of the now-line, behind the cells; it also
            // spans the gap above the row, so the pieces join up.
            if model.dayOffset == 0, nowX >= scroll, nowX <= scroll + trackWidth {
                Rectangle()
                    .fill(LiveTVTokens.Color.live)
                    .frame(width: Self.nowLineWidth, height: G.rowHeight + G.rowGap)
                    .frame(height: G.rowHeight, alignment: .bottom)
                    .alignmentGuide(.leading) { _ in -(nowX - Self.nowLineWidth / 2) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if programmes.isEmpty {
                placeholderCell(layout: layout, loaded: loaded)
                    .alignmentGuide(.leading) { _ in -scroll }
            }
            ForEach(programmes, id: \.start) { programme in
                if let cell = layout.cell(start: programme.start, stop: programme.stop) {
                    let shown = LiveTVEPGGrid.onScreen(cell, scroll: scroll, trackWidth: trackWidth)
                    programmeCell(programme, cell: cell, shown: shown, now: now)
                        .equatable()
                        .alignmentGuide(.leading) { _ in -shown.x }
                }
            }
        }
        // The row's programmes slide as one piece (see LiveTVEPGGrid). Moved
        // by layout, not `.offset`: tvOS resolves focus from layout frames.
        .geometryGroup()
        .padding(.leading, -scroll)
        // The programmes' own alignment guides carry through to here, and the
        // frame would line itself up with the timeline's start, undoing the
        // scroll. It lines up with this view's edge instead.
        .alignmentGuide(.leading) { _ in 0 }
        .frame(width: trackWidth, height: G.rowHeight, alignment: .topLeading)
        // Clip horizontally only, so a focused cell's lift isn't cut: a
        // rectangle clip 60 pt taller than the row (cheap; a mask isn't).
        .padding(.vertical, 60)
        .clipped()
        .padding(.vertical, -60)
        .animation(scrollAnimation, value: scroll)
        // Listings arriving (a row coming into view, another day) fade in.
        .animation(reduceMotion ? nil : LiveTVTokens.crossfade, value: loaded)
    }

    private func programmeCell(_ p: LiveTVProgramme, cell: LiveTVGuideLayout.Cell, shown: (x: CGFloat, width: CGFloat),
                               now: Date) -> LiveTVGuideCell {
        let status = LiveTVGuideLayout.status(start: p.start, stop: p.stop, now: now)
        return LiveTVGuideCell(
            channel: channel, programme: p, status: status, width: shown.width,
            // A programme that began left of the visible track starts at the
            // track's edge with ‹ and "Started 06:00".
            continues: cell.startsBeforeWindow || shown.x > cell.x,
            // Over the part drawn, so the bar ends at the now-line.
            progress: status == .live
                ? LiveTVGuideLayout.progress(start: model.layout.date(atX: shown.x),
                                             stop: model.layout.date(atX: shown.x + shown.width), now: now)
                : nil,
            leadingBleed: min(shown.x - cell.x, LiveTVEPGGrid.drawLead),
            trailingBleed: min(cell.x + cell.width - (shown.x + shown.width), LiveTVEPGGrid.drawLead),
            focus: focus, onPlay: onPlay
        )
    }

    /// A row with no listings in view still needs a focus target so Up/Down
    /// passes through it.
    private func placeholderCell(layout: LiveTVGuideLayout, loaded: Bool) -> some View {
        let id = LiveTVGuideCellID(streamID: channel.streamID, start: layout.origin)
        return Button {
            onPlay(channel, nil)
        } label: {
            LiveTVProgrammeCellLabel(
                title: loaded ? LiveTVChannelStyle.displayName(channel.name) : "",
                time: loaded ? LiveTVText.noListings : "",
                continues: false, progress: nil, isPast: false
            )
            .frame(width: max(trackWidth - 8, 200), height: G.rowHeight, alignment: .topLeading)
        }
        .buttonStyle(LiveTVCellStyle(status: .upcoming, width: max(trackWidth - 8, 200)))
        .focused(focus, equals: .cell(id))
    }
}

/// One programme in a row. `Equatable` on what it draws, so a scroll redraws
/// only the programmes cut by the track's edges: the rest keep their width and
/// just move with the row. (The theme and reminders are read here, so a change
/// to either still redraws it.)
struct LiveTVGuideCell: View, Equatable {
    let channel: LiveTVChannel
    let programme: LiveTVProgramme
    let status: LiveTVGuideLayout.Status
    /// The drawn width (the part on screen, for one running off an edge).
    let width: CGFloat
    /// Began left of what is drawn: ‹ and "Started 06:00".
    let continues: Bool
    /// How far through the drawn part now is; nil unless it is on now.
    let progress: Double?
    let leadingBleed: CGFloat
    let trailingBleed: CGFloat
    var focus: FocusState<LiveTVGuideFocus?>.Binding
    var onPlay: (LiveTVChannel, LiveTVProgramme?) -> Void

    private typealias G = LiveTVTokens.Guide

    /// The closure and the focus binding don't change what is drawn.
    static func == (a: Self, b: Self) -> Bool {
        a.width == b.width && a.status == b.status && a.continues == b.continues && a.progress == b.progress
            && a.leadingBleed == b.leadingBleed && a.trailingBleed == b.trailingBleed
            && a.programme == b.programme && a.channel == b.channel
    }

    var body: some View {
        let p = programme
        let theme = LiveTVTheme.shared
        Button {
            onPlay(channel, p)
        } label: {
            LiveTVProgrammeCellLabel(
                title: p.displayTitle,
                time: continues
                    ? LiveTVText.started(LiveTVGuideFormat.clock(p.start)) + " – " + LiveTVGuideFormat.clock(p.stop)
                    : LiveTVGuideFormat.range(p.start, p.stop),
                continues: continues,
                progress: progress,
                isPast: false,
                accent: theme.genreBar(p.genre),
                reminded: status == .upcoming && LiveTVReminders.shared.isSet(
                    accountID: channel.accountID, streamID: channel.streamID, start: p.start),
                flags: p.flags
            )
            .frame(width: width, height: G.rowHeight, alignment: .topLeading)
        }
        .buttonStyle(LiveTVCellStyle(status: status, anchor: continues ? .leading : .center,
                                     genreFill: theme.genreFill(p.genre, status: status), width: width,
                                     leadingBleed: leadingBleed, trailingBleed: trailingBleed))
        // Press and hold Select: the guide opens the menu (LiveTVSelectHoldCatcher).
        .focused(focus, equals: .cell(LiveTVGuideCellID(streamID: channel.streamID, start: p.start)))
        .accessibilityLabel(Text(verbatim: [channel.name, p.displayTitle, LiveTVProgrammeBadges.spoken(p.flags),
                                            LiveTVGuideFormat.range(p.start, p.stop)]
            .filter { !$0.isEmpty }.joined(separator: ", ")))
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
    /// LIVE / NEW badges after the title (the title gives way first).
    var flags: LiveTVProgrammeFlags = []
    /// The part of the cell left of the visible track: the text starts after it.
    var leadingInset: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if continues {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                }
                Text(title).font(.liveTV(19, .semibold)).lineLimit(1)
                if !flags.isEmpty {
                    LiveTVProgrammeBadges(flags: flags)
                        .layoutPriority(1)
                }
                if reminded {
                    Image(systemName: "bell.fill").font(.system(size: 13, weight: .bold)).opacity(0.8)
                }
            }
            Text(time)
                .font(.liveTV(15))
                .opacity(0.62)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.leading, leadingInset)
        .padding(.top, 13)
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

/// The inset progress bar of an airing cell, shown only while it is focused
/// (the hero above shows it too): unfocused, every cell looks the same.
struct LiveTVCellProgress: View {
    var fraction: Double
    @Environment(\.isFocused) private var isFocused

    var body: some View {
        LiveTVProgressBar(
            fraction: fraction, height: 4,
            track: Color.black.opacity(0.12),
            fill: Color.liveTVSelectionText
        )
        .opacity(isFocused ? 1 : 0)
    }
}

/// Programme cell: one look for every cell not in focus, whether it has
/// ended, is on or is still to come (it used to change with the time: dimmer
/// to the left of now, brighter with a progress bar at now, which read as
/// cells changing state as the guide scrolled); focused, the selection
/// colour with dark text, scale 1.045 and a soft lift.
struct LiveTVCellStyle: ButtonStyle {
    var status: LiveTVGuideLayout.Status
    /// Where the focus lift grows from: the leading edge for a programme that
    /// started before the window, so it never grows past the guide's edge.
    var anchor: UnitPoint = .center
    /// The genre's fill when programme colours tint whole cells.
    var genreFill: Color? = nil
    /// The cell's drawn width. Focused, it grows by at most `maxSideGrowth`
    /// a side: a 1.045 scale made a two-hour programme 40 pt wider and run
    /// over its neighbours. A long cell barely grows; the selection colour
    /// and its lift mark it.
    var width: CGFloat? = nil
    /// How much of the programme lies past the drawn cell on each side (a
    /// programme running off the track's edge is drawn from that edge, see
    /// `LiveTVEPGGrid.onScreen`). The fill extends over it, under the
    /// track's clip. While the track scrolls, the drawn frame's edge stops at
    /// the track's edge while the programmes around it move on, so the fill
    /// of the drawn part alone opened a gap at the edge on every scroll that
    /// closed as it settled: a judder each press. The fill over the whole
    /// programme moves in one piece with the rest.
    var leadingBleed: CGFloat = 0
    var trailingBleed: CGFloat = 0
    /// Every unfocused cell's fill (of the theme's surface colour).
    static let restingFill: Double = 0.08
    /// Under half the 8 pt gap, so a focused cell never touches the next one
    /// (grown from its leading edge, all 6 pt land on the right: 2 pt left).
    static let maxSideGrowth: CGFloat = 3

    /// The focused scale for a cell `width` wide (both axes, so text isn't
    /// stretched): the design's 1.045 for a short programme, less for a
    /// long one.
    static func focusScale(width: CGFloat?) -> CGFloat {
        let full = LiveTVTokens.Focus.cellScale
        guard let width, width > 0 else { return full }
        return min(full, (width + 2 * maxSideGrowth) / width)
    }

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, status: status, anchor: anchor, genreFill: genreFill,
                   scale: Self.focusScale(width: width), leadingBleed: max(leadingBleed, 0),
                   trailingBleed: max(trailingBleed, 0))
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let status: LiveTVGuideLayout.Status
        let anchor: UnitPoint
        let genreFill: Color?
        let scale: CGFloat
        let leadingBleed: CGFloat
        let trailingBleed: CGFloat
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(foreground)
                // Text and progress bar stay inside the cell: a rectangle clip
                // (the 18 pt inset keeps them off the rounded corners), which
                // unlike a rounded clip needs no offscreen pass per cell.
                .clipped()
                .background(
                    shape.liveTVSelectionFill(fill, focused: isFocused, shadowOpacity: LiveTVTokens.Focus.shadowOpacity,
                                              radius: LiveTVTokens.Focus.shadowRadius, y: LiveTVTokens.Focus.shadowY)
                        .padding(.leading, -leadingBleed)
                        .padding(.trailing, -trailingBleed)
                )
                .scaleEffect(isFocused ? scale : 1, anchor: anchor)
                .zIndex(isFocused ? 4 : 0)
                .animation(reduceMotion ? nil : LiveTVTokens.focusSpring, value: isFocused)
        }

        private var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: LiveTVTokens.Guide.cellRadius, style: .continuous)
        }

        /// Unfocused (focused, the selection draws).
        private var fill: Color {
            genreFill ?? LiveTVTheme.shared.surface(LiveTVCellStyle.restingFill)
        }

        private var foreground: Color {
            isFocused ? .liveTVSelectionText : .white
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
