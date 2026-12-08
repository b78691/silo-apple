#if os(tvOS)
import AetherEngine
import SwiftUI
import UIKit

/// The live player (designs 03 and 04): video, the channel badge and clock,
/// the programme scrubber and the transport row. Up/Down swipes or clicks
/// zap channels within the category while the controls are hidden.
struct LivePlayerView: View {
    @Bindable var model: LivePlayerModel
    /// The guide shown as an overlay by Guide and Channels (nil in demo).
    var guideModel: LiveTVGuideModel? = nil
    var onClose: () -> Void

    enum Control: Hashable { case back, playPause, forward, live, guide, channels, menu, close }
    enum Overlay: Equatable { case guide, channels, menu }
    @FocusState private var focus: Control?
    @State private var hideTask: Task<Void, Never>?
    @State private var overlay: Overlay?
    @State private var guideFocusToken = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showMenu: Bool { overlay == .menu }

    var body: some View {
        ZStack(alignment: .topLeading) {
            video
            scrim.opacity(model.controlsVisible && overlay == nil ? 1 : 0)
            topBar.opacity((model.controlsVisible || model.statsVisible) && overlay == nil ? 1 : 0)
            bottom.opacity(model.controlsVisible && overlay == nil ? 1 : 0)
                .disabled(overlay != nil)
            overlayLayer
            if model.statsVisible && overlay != .guide && overlay != .channels {
                LiveStatsHUD(model: model)
                    .padding(.top, 72)
                    .padding(.trailing, 72)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
            }
            if !model.controlsVisible && overlay == nil {
                // A focus owner while the controls are hidden: any click shows them.
                Color.clear
                    .contentShape(Rectangle())
                    .focusable()
                    .focusEffectDisabled()
                    .onMoveCommand { direction in
                        switch direction {
                        case .up: model.zap(-1)
                        case .down: model.zap(1)
                        default: showControls()
                        }
                    }
                    .onTapGesture { showControls() }
            }
            LiveTVSwipeCatcher(isActive: !model.controlsVisible && overlay == nil) { up in model.zap(up ? -1 : 1) }
                .frame(width: 0, height: 0)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .background(Color.black)
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: model.controlsVisible)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: overlay)
        .onExitCommand {
            if overlay != nil { closeOverlay() }
            else if model.controlsVisible { model.controlsVisible = false }
            else { onClose() }
        }
        .onPlayPauseCommand { model.togglePlayPause(); showControls() }
        .onAppear {
            model.start()
            focus = .playPause
            scheduleHide()
        }
        .onDisappear { model.stop() }
        .onChange(of: focus) { _, _ in scheduleHide() }
    }

    // MARK: Overlays

    @ViewBuilder
    private var overlayLayer: some View {
        switch overlay {
        case .guide, .channels:
            if let guideModel {
                LiveTVGuideView(
                    model: guideModel,
                    focusRequest: guideFocusToken,
                    isOverlay: true,
                    onTopMenuFocusRequest: { closeOverlay() },
                    onWatch: { channel, programme, fromStart in
                        guard let request = LiveTVPlaybackRequest.make(
                            channel: channel, programme: programme, fromStart: fromStart, lineup: guideModel.channels
                        ) else { return }
                        model.switchTo(request.channel, lineup: request.lineup, mode: request.mode)
                        closeOverlay()
                    }
                )
                .transition(.opacity)
            }
        case .menu:
            LivePlaybackMenu(model: model) { closeOverlay() }
                .padding(.top, 72)
                .padding(.trailing, 72)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        case nil:
            EmptyView()
        }
    }

    private func open(_ next: Overlay) {
        hideTask?.cancel()
        overlay = next
        guard let guideModel, next != .menu else { return }
        if next == .guide, let id = model.programme.map({ LiveTVGuideCellID(streamID: model.channel.streamID, start: $0.start) }),
           guideModel.channels.contains(where: { $0.streamID == model.channel.streamID }) {
            // Guide: the playing programme, in the grid.
            Task { @MainActor in
                await Task.yield()
                guideModel.requestFocus(.cell(id))
            }
        } else {
            // Channels: the categories sidebar.
            guideFocusToken += 1
        }
    }

    private func closeOverlay() {
        overlay = nil
        model.controlsVisible = true
        focus = .playPause
        scheduleHide()
    }

    // MARK: Layers

    @ViewBuilder
    private var video: some View {
        if let engine = model.engine {
            AetherPlayerSurface(engine: engine)
                .frame(width: 1920, height: 1080)
        } else {
            LiveTVDemoVideoBackdrop()
        }
    }

    /// 180°: black 55% → 0 at 22% → 0 at 48% → black 86%.
    private var scrim: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0.55), location: 0),
            .init(color: .clear, location: 0.22),
            .init(color: .clear, location: 0.48),
            .init(color: .black.opacity(0.86), location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            HStack(spacing: 18) {
                LiveTVChannelLogo(channel: model.channel, side: 72, cornerRadius: 16, monoSize: 19)
                    .shadow(color: .black.opacity(0.4), radius: 15, y: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(LiveTVText.channelNumber(model.channel.number))
                        .font(.liveTV(18, .semibold)).tracking(1)
                        .foregroundStyle(LiveTVTokens.Color.white(0.62))
                    Text(model.channel.name)
                        .font(.liveTV(26, .bold))
                        .foregroundStyle(.white)
                }
            }
            .padding(.top, 64)
            Spacer()
            if model.controlsVisible {
                VStack(alignment: .trailing, spacing: 8) {
                    Text(verbatim: LiveTVGuideFormat.clock(model.now))
                        .font(.liveTV(30, .semibold).monospacedDigit())
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.up")
                        Image(systemName: "chevron.down")
                        Text(LiveTVText.string("livetv.player.swipe", "Swipe to change channel"))
                    }
                    .font(.liveTV(18))
                    .foregroundStyle(LiveTVTokens.Color.white(0.6))
                }
                .foregroundStyle(.white)
                .padding(.top, 68)
            }
        }
        .padding(.horizontal, 160)
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "\(LiveTVChannelStyle.displayName(model.channel.name)) · \(subtitleState)")
                        .font(.liveTV(20))
                        .foregroundStyle(LiveTVTokens.Color.white(0.66))
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(model.programme?.title ?? LiveTVChannelStyle.displayName(model.channel.name))
                            .font(.liveTV(38, .bold)).tracking(-0.5)
                            .lineLimit(1)
                        if let p = model.programme {
                            Text(verbatim: LiveTVGuideFormat.range(p.start, p.stop))
                                .font(.liveTV(20))
                                .foregroundStyle(LiveTVTokens.Color.white(0.62))
                        }
                    }
                }
                Spacer(minLength: 40)
                if let next = model.upNext {
                    HStack(spacing: 12) {
                        Text(LiveTVText.string("livetv.player.upNext", "UP NEXT \(LiveTVGuideFormat.clock(next.start))"))
                            .font(.liveTV(14, .bold)).tracking(1.6)
                            .foregroundStyle(LiveTVTokens.Color.white(0.6))
                        Text(next.title).font(.liveTV(20, .semibold)).lineLimit(1)
                    }
                    .padding(.leading, 18).padding(.trailing, 22)
                    .frame(height: 52)
                    .background(Capsule().fill(Color(red: 28 / 255, green: 30 / 255, blue: 34 / 255).opacity(0.55)))
                    .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1.5))
                }
            }

            LiveScrubber(model: model)
                .frame(height: 30)
                .padding(.top, 36)

            HStack {
                HStack(spacing: 14) {
                    Text(verbatim: clockWithSeconds(model.playheadTime))
                    if model.secondsBehindNow >= 1 {
                        Text(LiveTVText.string("livetv.player.behind", "−\(Self.mmss(model.secondsBehindNow)) behind live"))
                            .font(.liveTV(22, .medium))
                            .foregroundStyle(LiveTVTokens.Color.white(0.62))
                    }
                }
                Spacer()
                Text(verbatim: rightTime)
            }
            .font(.liveTV(28, .semibold).monospacedDigit())
            .padding(.top, 22)

            controls.padding(.top, 28)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 160)
        .padding(.top, 690)
    }

    private var subtitleState: String {
        switch model.mode {
        case .live: return LiveTVText.string("livetv.player.live", "Live")
        case .catchUp: return LiveTVText.catchUp.capitalized
        }
    }

    private var rightTime: String {
        guard let p = model.programme else { return "" }
        let left = LiveTVGuideFormat.duration(max(p.stop.timeIntervalSince(model.now), 0))
        return LiveTVText.string("livetv.player.leftEnds", "\(left) left · Ends \(LiveTVGuideFormat.clock(p.stop))")
    }

    private func clockWithSeconds(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    static func mmss(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: Controls

    private var controls: some View {
        HStack {
            HStack(spacing: 12) {
                roundButton("gobackward.10", .back, label: LiveTVText.string("livetv.player.back10", "Back 10 seconds")) {
                    model.skip(by: -10)
                }
                roundButton(model.phase == .paused ? "play.fill" : "pause.fill", .playPause,
                            label: model.phase == .paused ? LiveTVText.string("livetv.player.play", "Play")
                                : LiveTVText.string("livetv.player.pause", "Pause")) {
                    model.togglePlayPause()
                }
                roundButton("goforward.30", .forward, label: LiveTVText.string("livetv.player.fwd30", "Forward 30 seconds")) {
                    model.skip(by: 30)
                }
                .opacity(model.canSkipForward ? 1 : 0.35)
                .disabled(!model.canSkipForward)

                liveButton.padding(.leading, 8)
            }
            Spacer()
            HStack(spacing: 12) {
                pillButton("rectangle.split.3x1", LiveTVText.string("livetv.player.guide", "Guide"), .guide) { open(.guide) }
                pillButton("list.bullet", LiveTVText.string("livetv.player.channels", "Channels"), .channels) { open(.channels) }
                pillButton("slider.horizontal.3", LiveTVText.string("livetv.player.menu", "Playback Menu"), .menu) {
                    open(.menu)
                }
                roundButton("xmark", .close, label: LiveTVText.string("livetv.player.exit", "Exit playback")) { onClose() }
            }
        }
        .focusSection()
    }

    private var liveButton: some View {
        let atEdge = model.isAtLiveEdge && model.phase != .paused
        return Button { model.goLive() } label: {
            HStack(spacing: 12) {
                Circle().fill(atEdge ? Color.white : LiveTVTokens.Color.live).frame(width: 10, height: 10)
                Text(atEdge ? LiveTVText.live : LiveTVText.string("livetv.player.goLive", "Go Live"))
                    .font(.liveTV(24, .semibold))
            }
            .padding(.horizontal, 26)
            .frame(height: 64)
        }
        .buttonStyle(LivePlayerControlStyle(fill: atEdge ? LiveTVTokens.Color.live : nil,
                                            border: atEdge ? LiveTVTokens.Color.live : nil))
        .focused($focus, equals: .live)
    }

    private func roundButton(_ symbol: String, _ id: Control, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .semibold))
                .frame(width: 66, height: 66)
        }
        .buttonStyle(LivePlayerControlStyle())
        .focused($focus, equals: id)
        .accessibilityLabel(Text(label))
    }

    private func pillButton(_ symbol: String, _ title: String, _ id: Control, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 21, weight: .semibold))
                Text(title).font(.liveTV(24, .semibold))
            }
            .padding(.horizontal, 26)
            .frame(height: 64)
        }
        .buttonStyle(LivePlayerControlStyle())
        .focused($focus, equals: id)
    }

    private func showControls() {
        model.controlsVisible = true
        focus = .playPause
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            // Demo mode (no engine) keeps the controls up for screenshots.
            guard !Task.isCancelled, !showMenu, model.phase == .playing, model.engine != nil else { return }
            model.controlsVisible = false
        }
    }
}

/// The scrubber spans the current programme: solid where you can rewind,
/// dotted where it hasn't aired yet, a red tick at the live edge and the
/// white thumb at the playhead.
struct LiveScrubber: View {
    @Bindable var model: LivePlayerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let x = { (date: Date) -> CGFloat in self.x(for: date, width: width) }
            let liveX = x(model.now)
            let thumbX = x(model.playheadTime)
            ZStack(alignment: .topLeading) {
                // Not aired yet: dashes (10 on, 6 off).
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 15))
                    p.addLine(to: CGPoint(x: width, y: 15))
                }
                .stroke(LiveTVTokens.Color.white(0.22), style: StrokeStyle(lineWidth: 6, lineCap: .butt, dash: [10, 6]))
                // Aired: solid to the live edge; brighter where it can be rewound.
                Capsule().fill(LiveTVTokens.Color.white(0.4))
                    .frame(width: max(liveX, 0), height: 6)
                    .padding(.top, 12)
                Capsule().fill(Color.white)
                    .frame(width: max(thumbX, 0), height: 6)
                    .padding(.top, 12)
                RoundedRectangle(cornerRadius: 2).fill(LiveTVTokens.Color.live)
                    .frame(width: 4, height: 18)
                    .shadow(color: LiveTVTokens.Color.live, radius: 5)
                    .padding(.leading, max(liveX - 2, 0))
                    .padding(.top, 6)
                Circle().fill(Color.white)
                    .frame(width: 30, height: 30)
                    .shadow(color: .black.opacity(0.45), radius: 7, y: 4)
                    .padding(.leading, max(thumbX - 15, 0))
            }
            .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: thumbX)
        }
    }

    private func x(for date: Date, width: CGFloat) -> CGFloat {
        guard let p = model.programme, p.duration > 0 else { return width }
        let f = min(max(date.timeIntervalSince(p.start) / p.duration, 0), 1)
        return CGFloat(f) * width
    }
}

/// Transport buttons: translucent dark with a hairline; focused they turn
/// near-white with dark content and scale 1.06.
struct LivePlayerControlStyle: ButtonStyle {
    var fill: Color? = nil
    var border: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, fill: fill, border: border)
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let fill: Color?
        let border: Color?
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? LiveTVTokens.Color.focusForeground : .white)
                .background(Capsule().fill(isFocused ? Color.white.opacity(0.95)
                                           : (fill ?? Color(red: 28 / 255, green: 30 / 255, blue: 34 / 255).opacity(0.55))))
                .overlay(Capsule().strokeBorder(isFocused ? .clear : (border ?? LiveTVTokens.Color.white(0.14)), lineWidth: 1.5))
                .scaleEffect(isFocused ? 1.06 : 1)
                .animation(LiveTVTokens.ease(0.25), value: isFocused)
        }
    }
}

/// The blurred stand-in picture from the player designs (demo mode only;
/// real playback shows video).
struct LiveTVDemoVideoBackdrop: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(liveTVHex: "#1b1f27"), Color(liveTVHex: "#0c0e12")], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 196 / 255, green: 126 / 255, blue: 58 / 255).opacity(0.42), .clear],
                           center: UnitPoint(x: 0.32, y: 0.38), startRadius: 0, endRadius: 420)
                .scaleEffect(x: 1.5, y: 1, anchor: UnitPoint(x: 0.32, y: 0.38))
            RadialGradient(colors: [Color(red: 52 / 255, green: 108 / 255, blue: 160 / 255).opacity(0.5), .clear],
                           center: UnitPoint(x: 0.76, y: 0.42), startRadius: 0, endRadius: 490)
                .scaleEffect(x: 800.0 / 700.0, y: 1, anchor: UnitPoint(x: 0.76, y: 0.42))
            UnevenRoundedRectangle(topLeadingRadius: 150, bottomLeadingRadius: 40, bottomTrailingRadius: 40, topTrailingRadius: 150)
                .fill(Color(red: 10 / 255, green: 12 / 255, blue: 16 / 255).opacity(0.55))
                .frame(width: 300, height: 520).blur(radius: 26)
                .padding(.leading, 520).padding(.top, 250)
            UnevenRoundedRectangle(topLeadingRadius: 160, bottomLeadingRadius: 40, bottomTrailingRadius: 40, topTrailingRadius: 160)
                .fill(Color(red: 10 / 255, green: 12 / 255, blue: 16 / 255).opacity(0.5))
                .frame(width: 320, height: 540).blur(radius: 26)
                .padding(.leading, 1140).padding(.top, 230)
            RoundedRectangle(cornerRadius: 24).fill(Color(red: 240 / 255, green: 240 / 255, blue: 245 / 255).opacity(0.08))
                .frame(width: 1160, height: 160).blur(radius: 10)
                .padding(.leading, 380).padding(.top, 640)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
    }
}

/// Up/Down swipes on the Siri Remote's touch surface. A swipe that finds no
/// focus target never reaches `onMoveCommand`, so the player listens on the
/// window while its controls are hidden.
struct LiveTVSwipeCatcher: UIViewRepresentable {
    var isActive: Bool
    var onSwipe: (_ up: Bool) -> Void

    func makeUIView(context: Context) -> CatcherView { CatcherView() }

    func updateUIView(_ view: CatcherView, context: Context) {
        view.isActive = isActive
        view.onSwipe = onSwipe
    }

    final class CatcherView: UIView {
        var isActive = false
        var onSwipe: ((Bool) -> Void)?
        private var recognizers: [UISwipeGestureRecognizer] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizers.forEach { $0.view?.removeGestureRecognizer($0) }
            recognizers = []
            guard let window else { return }
            for direction in [UISwipeGestureRecognizer.Direction.up, .down] {
                let r = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
                r.direction = direction
                r.cancelsTouchesInView = false
                window.addGestureRecognizer(r)
                recognizers.append(r)
            }
        }

        @objc private func swiped(_ r: UISwipeGestureRecognizer) {
            guard isActive else { return }
            onSwipe?(r.direction == .up)
        }
    }
}
#endif
