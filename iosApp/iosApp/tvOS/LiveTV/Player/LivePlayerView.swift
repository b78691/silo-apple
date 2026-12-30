#if os(tvOS)
import AetherEngine
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The live player (designs 03 and 04): video, the channel badge and clock,
/// the programme scrubber and the transport row. Up/Down swipes or clicks
/// zap channels within the category while the controls are hidden.
struct LivePlayerView: View {
    @Bindable var model: LivePlayerModel
    /// The guide shown as an overlay by Guide and Channels (nil in demo).
    var guideModel: LiveTVGuideModel? = nil
    /// Multiview with this channel (nil: no button, as in demo mode).
    var onMultiview: (() -> Void)? = nil
    /// Demo mode (screenshots): a panel open from the start.
    var demoOverlay: Overlay? = nil
    var onClose: () -> Void

    /// `catcher` is the invisible full-screen focus owner while the controls
    /// are hidden.
    enum Control: Hashable {
        case catcher, back, playPause, forward, live, favourite, previous, sports, multiview, guide, audio, menu, close, problemRetry, problemLive
        /// "Try HD version" on the problem card.
        case problemBackup(Int)
        /// "Other channels in UK Sports" on the problem card.
        case problemCategory
        case matchStats, statsPanel, statsTicker, statsOff
        /// "This channel keeps buffering": Try HLS / MPEG-TS, Larger buffer, dismiss.
        case healthFormat, healthBuffer, healthDismiss
    }
    private static let healthControls: Set<Control> = [.healthFormat, .healthBuffer, .healthDismiss]
    private var isOnHealthNotice: Bool { focus.map { Self.healthControls.contains($0) } ?? false }
    /// Where focus goes as the controls come up: Try again with a problem
    /// showing, the buffering notice's first fix with that showing, else
    /// Play/Pause.
    private var focusWhenControlsShow: Control {
        if model.problem != nil { return problemFirstControl }
        if model.healthWarning && overlay == nil { return healthFirstControl }
        return .playPause
    }
    /// The problem card's first button: a backup channel, else Try again.
    private var problemFirstControl: Control { model.backups.isEmpty ? .problemRetry : .problemBackup(0) }
    /// The notice's first button: the other format on a live channel, else
    /// Larger buffer, else dismiss.
    private var healthFirstControl: Control {
        if case .live = model.mode { return .healthFormat }
        return IPTVSettings.shared.bufferSize != .large ? .healthBuffer : .healthDismiss
    }
    enum Overlay: Equatable { case guide, audio, menu, numberPad, sports, miniGuide, category(IPTVCategoryChannels) }
    /// The Select press now going on began while the controls were hidden,
    /// or just after a resting finger brought them up: it only shows the
    /// controls, and must not also press the button focus lands on
    /// (Play/Pause, which paused the stream). Set as each press begins.
    @State private var clickOnlyReveals = false
    /// When a resting finger last brought the controls up (the click that
    /// follows the rest is part of the same gesture).
    @State private var touchRevealedAt: Date?
    /// Sports: the score of the game on this channel and the other games on.
    private let sports = SportsCenter.shared
    @State private var sportsFollowing = false
    @FocusState private var focus: Control?
    @State private var hideTask: Task<Void, Never>?
    @State private var focusTask: Task<Void, Never>?
    @State private var overlay: Overlay?
    @State private var guideFocusToken = 0
    /// The now/next banner shown after a zap while the controls are hidden.
    @State private var bannerVisible = false
    @State private var bannerTask: Task<Void, Never>?
    /// Ends "This channel keeps buffering" after `healthNoticeSeconds`.
    @State private var healthNoticeTask: Task<Void, Never>?
    static let healthNoticeSeconds: Double = 10
    /// Connections in use per provider, asked only while the controls are up.
    @State private var connections = LiveConnectionsMonitor()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Hidden under the guide (it keeps playing, with sound): a picture
            // changing behind a full-screen guide made the whole guide be
            // composited again for every video frame, which is what made
            // scrolling there choppy. It fades back as the guide closes.
            video.opacity(overlay == .guide ? 0 : 1)
            hiddenControlsCatcher
            scrim.opacity(model.controlsVisible && overlay == nil ? 1 : 0)
            statusLayer
            topBar.opacity((model.controlsVisible || model.statsVisible) && overlay == nil ? 1 : 0)
            // Hidden controls are switched off as well as faded, so focus
            // can't stay on an invisible button.
            bottom.opacity(controlsShown ? 1 : 0)
                .disabled(!controlsShown)
            if bannerVisible && !model.controlsVisible && overlay == nil {
                LiveTVZapBanner(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 80)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            if model.healthWarning && overlay == nil {
                healthNotice
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.top, 64)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let flashMessage {
                Text(flashMessage)
                    .font(.liveTV(22, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 28)
                    .frame(height: 64)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.top, 150)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            // Live match stats: out of the way while the controls, a panel
            // or the zap banner (where the strip goes) are up.
            if showsMatchStats {
                // It keeps its own one-second clock: reading `model.now` here
                // would redraw the whole player every second.
                LiveMatchStatsOverlay(controller: model.matchStats, hideScores: sports.hideScores,
                                      onLeft: model.statsVisible)
                    .transition(.opacity)
            }
            overlayLayer
            if model.statsVisible && overlay != .guide {
                LiveStatsHUD(model: model, onClose: { model.statsVisible = false })
                    .padding(.top, 72)
                    .padding(.trailing, 72)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
            }
            LiveTVRemoteTouchCatcher(
                swipesActive: !model.controlsVisible && overlay == nil,
                restActive: overlay == nil,
                onSwipe: { up in model.zap(up ? -1 : 1) },
                onRest: { isRepeat in fingerRested(isRepeat: isRepeat) },
                onSelectDown: { selectPressBegan() }
            )
            .frame(width: 0, height: 0)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .background(Color.black)
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: model.controlsVisible)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: overlay)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: bannerVisible)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.35), value: model.healthWarning)
        // The warning goes 10 seconds after it appears (it comes back only if
        // the channel keeps buffering after that).
        .onChange(of: model.healthWarning) { _, warning in
            healthNoticeTask?.cancel()
            guard warning else {
                // Gone (a fix, dismissed, settled) while focus was on it.
                if isOnHealthNotice { moveFocus(to: model.controlsVisible ? .playPause : .catcher) }
                return
            }
            // Its fixes are one press away: the controls come up with focus
            // on the first one. (It used to say only that it was buffering
            // until a press; by the time focus could be moved up to it, the
            // controls or the notice had gone.)
            if overlay == nil {
                if model.controlsVisible { moveFocus(to: healthFirstControl) } else { model.controlsVisible = true }
                scheduleHide()
            }
            healthNoticeTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(Self.healthNoticeSeconds * 1_000_000_000))
                // Never taken away from under the viewer's focus.
                while !Task.isCancelled, isOnHealthNotice {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                guard !Task.isCancelled else { return }
                model.dismissHealthWarning()
            }
        }
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: model.statsVisible)
        .onExitCommand {
            if statsPickerOpen { statsPickerOpen = false; focusSoon(.matchStats) }
            else if overlay != nil { closeOverlay() }
            else if model.controlsVisible { model.controlsVisible = false }
            // The stats panel goes before the player does.
            else if model.statsVisible { model.statsVisible = false }
            else { onClose() }
        }
        .onPlayPauseCommand { model.togglePlayPause(); showControls() }
        .onAppear {
            IPTVOnAir.shared.playerOpen = true
            LiveTVActivity.shared.enter(.player)
            // Scores for the game on this channel, once Sports has been set up.
            sports.reloadPreferences()
            if sports.country != nil, !sportsFollowing {
                sportsFollowing = true
                sports.beginLiveUpdates()
                Task { await sports.load() }
            }
            model.start()
            moveFocus(to: .playPause)
            scheduleHide()
            updateConnections()
            if let demoOverlay { open(demoOverlay) }
        }
        .onDisappear {
            IPTVOnAir.shared.playerOpen = false
            LiveTVActivity.shared.leave(.player)
            hideTask?.cancel()
            focusTask?.cancel()
            bannerTask?.cancel()
            healthNoticeTask?.cancel()
            connections.stop()
            model.matchStats.stop()
            model.stop()
            if sportsFollowing {
                sportsFollowing = false
                sports.endLiveUpdates()
            }
        }
        .onChange(of: model.controlsVisible) { _, _ in updateConnections() }
        // Another provider's channel: its line moves to the top, and the
        // counts change with the stream.
        // Live match stats follow the channel, the programme and what's on
        // screen too. One modifier for all of it: more links in this chain
        // are more than the type checker manages in time.
        .modifier(matchStatsFollower)
        // The sleep timer ran out.
        .onChange(of: model.sleepTriggered) { _, triggered in if triggered { onClose() } }
        // A reminded programme starting while something else plays.
        .alert(LiveTVText.string("livetv.reminder.title", "Starting now"),
               isPresented: Binding(get: { reminderToShow },
                                    set: { if !$0 { LiveTVReminders.shared.dismissDue() } }),
               presenting: LiveTVReminders.shared.due) { reminder in
            Button(LiveTVText.string("livetv.reminder.watch", "Watch")) { watch(reminder) }
            Button(LiveTVText.string("livetv.reminder.dismiss", "Dismiss"), role: .cancel) {}
        } message: { reminder in
            Text(verbatim: "\(reminder.title) · \(reminder.channelName)")
        }
        // A zap with the controls hidden: what's on, for a few seconds.
        .onChange(of: model.channel.streamID) { _, _ in
            guard !model.controlsVisible else { return }
            showBanner()
        }
        .onChange(of: focus) { _, new in focusChanged(to: new) }
        .onChange(of: model.controlsVisible) { _, visible in
            // Hiding (timer, Menu) hands focus to the catcher, so the next
            // click or touch reaches it; showing puts it on Play/Pause.
            // With a problem showing, its Try again takes focus instead.
            moveFocus(to: visible ? focusWhenControlsShow : .catcher)
        }
        .onChange(of: model.phase) { _, phase in
            // Paused, the controls stay; playing again, the countdown restarts.
            if phase == .playing, model.controlsVisible { scheduleHide() }
        }
        // A failure: the controls come up and focus goes to the card's first button.
        .onChange(of: model.problem) { _, problem in
            guard problem != nil, overlay == nil else { return }
            hideTask?.cancel()
            model.controlsVisible = true
            moveFocus(to: problemFirstControl)
        }
        // "Starting…" only once a start is taking a moment.
        .task(id: waitingKey) {
            waitingShown = false
            guard !waitingKey.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            waitingShown = true
        }
    }

    /// Not for the channel already on screen: its programme starts by itself.
    private var reminderToShow: Bool {
        guard overlay == nil, let due = LiveTVReminders.shared.due else { return false }
        if case .live = model.mode, due.accountID == model.channel.accountID, due.streamID == model.channel.streamID { return false }
        return true
    }

    private var controlsShown: Bool { model.controlsVisible && overlay == nil }

    private var matchStatsFollower: LiveMatchStatsFollower {
        LiveMatchStatsFollower(model: model, fixtureID: sports.liveFixture(on: model.channel)?.id,
                               guideOpen: overlay == .guide, onChannelChange: { updateConnections() })
    }

    private var showsMatchStats: Bool {
        guard model.matchStats.isOn, model.matchStats.target != nil, case .live = model.mode else { return false }
        if model.matchStats.layout == .ticker && bannerVisible { return false }
        return overlay == nil && !model.controlsVisible
    }


    /// Asks the providers while the controls are up; stops when they go.
    private func updateConnections() {
        if model.controlsVisible, guideModel != nil {
            connections.start(playingAccountID: model.channel.accountID)
        } else {
            connections.stop()
        }
    }

    /// While the controls are hidden this full-screen layer holds focus:
    /// a click shows the controls, Up/Down changes channel, Left/Right do
    /// what Settings › Playback › Left and Right says.
    /// Always in the hierarchy (switched off while the controls show), so
    /// focus can be handed to it in the same update that hides them.
    private var hiddenControlsCatcher: some View {
        Color.clear
            .frame(width: 1920, height: 1080)
            .contentShape(Rectangle())
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .catcher)
            .onMoveCommand { direction in
                switch direction {
                case .up: model.zap(-1)
                case .down: model.zap(1)
                case .left, .right: sidePressed(direction)
                default: showControls()
                }
            }
            .onTapGesture { showControls() }
            .disabled(model.controlsVisible || overlay != nil)
            .accessibilityLabel(Text(LiveTVText.string("livetv.player.showControls", "Show playback controls")))
            // The player switched to a backup by itself: say so. (Here, on a
            // layer that is always there: `body`'s own chain is at the type
            // checker's limit.)
            .onChange(of: model.backupNotice) { _, notice in
                guard let notice else { return }
                flash(notice.text)
                UIAccessibility.post(notification: .announcement, argument: notice.text)
            }
    }

    /// A finger resting on the remote's touch surface: brings the controls
    /// back, or keeps them up while they show.
    /// isRepeat: the finger has stayed; it keeps the controls up, but never
    /// brings them back after Back or the timer hid them.
    private func fingerRested(isRepeat: Bool) {
        if model.controlsVisible {
            scheduleHide()
        } else if !isRepeat, overlay == nil {
            // The click a resting finger often turns into only shows them too.
            touchRevealedAt = Date()
            showControls()
        }
    }

    /// Focus moves after the update that enables its target has landed.
    ///
    /// The controls are switched on in the same update that switches the
    /// catcher off, and the focus engine can refuse a target that isn't
    /// enabled yet: a single attempt sometimes landed nowhere, leaving no
    /// focus at all (the controls showed but nothing could be moved or
    /// pressed). So it tries again until focus is where it belongs, for
    /// about a second at most, and stops as soon as the user has moved it.
    private func moveFocus(to target: Control) {
        focusTask?.cancel()
        focusTask = Task { @MainActor in
            for wait in Self.focusRetries {
                if wait == 0 { await Task.yield() } else { try? await Task.sleep(nanoseconds: wait * 1_000_000) }
                guard !Task.isCancelled, overlay == nil else { return }
                if Self.focusSettled(focus, target: target) { return }
                focus = target
            }
        }
    }

    /// Milliseconds before each attempt (0: the next run-loop turn).
    static let focusRetries: [UInt64] = [0, 40, 100, 200, 350, 600]

    /// Focus is in the right place for `target`: on the catcher while the
    /// controls are hidden, on any control while they show.
    /// The buffering notice's and the backup buttons are asked for by name: focus already on
    /// another control (Play/Pause) has to move up to them.
    nonisolated static func focusSettled(_ focus: Control?, target: Control) -> Bool {
        guard let focus else { return false }
        switch target {
        case .catcher: return focus == .catcher
        case .healthFormat, .healthBuffer, .healthDismiss, .problemBackup: return focus == target
        default: return focus != .catcher
        }
    }

    // MARK: Overlays

    @ViewBuilder
    private var overlayLayer: some View {
        switch overlay {
        case .guide:
            if let guideModel {
                IPTVGuideView(
                    model: guideModel,
                    focusRequest: guideFocusToken,
                    isOverlay: true,
                    onTopMenuFocusRequest: { closeOverlay() },
                    onWatch: { channel, programme, fromStart in
                        let request = LiveTVPlaybackRequest.make(
                            channel: channel, programme: programme, fromStart: fromStart, lineup: guideModel.channels
                        )
                        model.switchTo(request.channel, lineup: request.lineup, mode: request.mode)
                        closeOverlay()
                    }
                )
                .transition(.opacity)
            }
        case .menu:
            LivePlaybackMenu(model: model, onClose: { closeOverlay() }, onNumberPad: { open(.numberPad) },
                             onFavourite: { toggleFavourite() })
                .padding(.top, 72)
                .padding(.trailing, 72)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        case .audio:
            LivePlayerAudioPanel(model: model, onClose: { closeOverlay() })
                .padding(.top, 72)
                .padding(.trailing, 72)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        case .sports:
            SportsLiveGamesPanel(playing: model.channel, onPick: { channel, lineup in
                model.switchTo(channel, lineup: lineup)
                closeOverlay()
            }, onClose: { closeOverlay() })
                .padding(.top, 72)
                .padding(.trailing, 72)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        case .miniGuide:
            LivePlayerMiniGuide(model: model, onPick: { channel in
                let lineup = model.lineup.contains { $0.streamID == channel.streamID } ? model.lineup : []
                model.switchTo(channel, lineup: lineup)
                closeMiniGuide()
            }, onClose: { closeMiniGuide() })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        case .category(let category):
            LivePlayerMiniGuide(model: model, category: category, onPick: { channel in
                model.switchTo(channel, lineup: category.channels)
                closeMiniGuide()
            }, onClose: { closeCategory() })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        case .numberPad:
            LiveTVNumberPad { number in
                closeOverlay()
                Task {
                    if !(await model.tune(number: number)) {
                        flash(LiveTVText.string("livetv.player.noChannel", "There is no channel \(number)."))
                    }
                }
            } onCancel: {
                closeOverlay()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        case nil:
            EmptyView()
        }
    }

    private func open(_ next: Overlay) {
        hideTask?.cancel()
        overlay = next
        guard let guideModel, next == .guide else { return }
        if let id = model.programme.map({ LiveTVGuideCellID(streamID: model.channel.streamID, start: $0.start) }),
           guideModel.channels.contains(where: { $0.streamID == model.channel.streamID }) {
            // The playing programme, in the grid.
            Task { @MainActor in
                await Task.yield()
                guideModel.requestFocus(.cell(id))
            }
        } else {
            // A channel that isn't in the guide's group (a Sports game):
            // the groups list.
            guideFocusToken += 1
        }
    }

    private func closeOverlay() {
        overlay = nil
        model.controlsVisible = true
        moveFocus(to: .playPause)
        scheduleHide()
    }

    /// The category's channels go back to the problem card they came from.
    private func closeCategory() {
        guard model.problem != nil else { closeMiniGuide(); return }
        overlay = nil
        model.controlsVisible = true
        focusSoon(model.categoryChannels == nil ? problemFirstControl : .problemCategory)
    }

    /// The mini guide goes back to the picture alone (it was opened from
    /// full screen); a channel picked in it shows the zap banner.
    private func closeMiniGuide() {
        overlay = nil
        if model.controlsVisible { moveFocus(to: .playPause); scheduleHide() } else { moveFocus(to: .catcher) }
    }

    /// Left or Right with the controls hidden, as Settings › Playback ›
    /// Left and Right says.
    private func sidePressed(_ direction: MoveCommandDirection) {
        let isLeft = direction == .left
        switch IPTVSettings.shared.playerLeftRight {
        case .previousAndGuide:
            if isLeft { playPreviousChannel() } else { open(.miniGuide) }
        case .guideAndPrevious:
            if isLeft { open(.miniGuide) } else { playPreviousChannel() }
        case .skip:
            if !isLeft, !model.canSkipForward {
                flash(LiveTVText.string("livetv.player.alreadyLive", "You're watching live"))
                return
            }
            model.skip(by: isLeft ? -10 : 30)
            flash(isLeft ? LiveTVText.string("livetv.player.skippedBack", "− 10 s")
                         : LiveTVText.string("livetv.player.skippedForward", "+ 30 s"))
        case .showControls:
            showControls()
        }
    }

    /// Back to the channel watched before, or a word that there isn't one yet.
    private func playPreviousChannel() {
        guard model.previousChannel != nil else {
            flash(LiveTVText.string("livetv.player.noPrevious", "No previous channel yet"))
            return
        }
        model.playPrevious()
    }

    /// A Select press started: decide whether it only brings the controls up.
    private func selectPressBegan() {
        let justRevealed = touchRevealedAt.map { Date().timeIntervalSince($0) < Self.revealGrace } ?? false
        clickOnlyReveals = (!model.controlsVisible && overlay == nil) || justRevealed
        touchRevealedAt = nil
    }

    /// How long after a resting finger brings the controls up a click still
    /// counts as part of bringing them up.
    static let revealGrace: TimeInterval = 1.5

    /// A control's action, unless the click pressing it is the one that
    /// brought the controls up.
    private func unlessRevealing(_ action: () -> Void) {
        if clickOnlyReveals {
            clickOnlyReveals = false
            scheduleHide()
            return
        }
        action()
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

    // MARK: Status and problems

    @State private var waitingShown = false

    /// What is being waited for, or "" when nothing is.
    private var waitingKey: String {
        if model.isDiagnosing { return "diagnosing" }
        switch model.phase {
        case .starting: return "starting#\(model.channel.streamID)"
        case .buffering: return "buffering"
        case .reconnecting: return "reconnecting"
        default: return ""
        }
    }

    private var waitingText: String {
        if model.isDiagnosing {
            return LiveTVText.string("livetv.problem.checking", "It's not starting. Checking with your provider…")
        }
        switch model.phase {
        case .reconnecting: return LiveTVText.string("livetv.player.reconnecting", "Reconnecting…")
        case .buffering: return LiveTVText.string("livetv.player.buffering", "Buffering…")
        default:
            if case .catchUp = model.mode { return LiveTVText.string("livetv.player.loadingReplay", "Loading the replay…") }
            return LiveTVText.string("livetv.player.starting", "Starting \(LiveTVChannelStyle.displayName(model.channel.name))…")
        }
    }

    /// The problem card while something failed; otherwise "Starting…" (or
    /// Reconnecting, Buffering, Checking) once a wait has lasted a moment,
    /// so a stream that doesn't come is never just a black screen.
    @ViewBuilder
    private var statusLayer: some View {
        if let problem = model.problem, overlay == nil {
            problemCard(problem)
                .frame(maxWidth: .infinity)
                .padding(.top, 230)
                .transition(.opacity)
        } else if waitingShown, !waitingKey.isEmpty, overlay == nil {
            HStack(spacing: 16) {
                ProgressView().tint(.white)
                Text(waitingText).font(.liveTV(24, .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 30)
            .frame(height: 76)
            .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.78)))
            .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func problemCard(_ problem: LivePlaybackProblem) -> some View {
        let sideColor: Color = {
            switch problem.side {
            case .provider: return LiveTVTokens.Color.warning
            case .network: return Color(liveTVHex: "8BDCFF")
            case .app: return LiveTVTokens.Color.destructiveText
            }
        }()
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: problem.side == .app ? "exclamationmark.triangle.fill"
                      : problem.side == .network ? "wifi.exclamationmark" : "antenna.radiowaves.left.and.right.slash")
                    .font(.system(size: 18, weight: .bold))
                Text(problem.sideLabel).font(.liveTV(15, .bold)).tracking(1.8)
            }
            .foregroundStyle(sideColor)
            Text(problem.title).font(.liveTV(34, .bold)).fixedSize(horizontal: false, vertical: true)
            Text(problem.detail).font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.78))
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "\(LiveTVChannelStyle.displayName(model.channel.name)) · \(subtitleState)")
                .font(.liveTV(17)).foregroundStyle(LiveTVTokens.Color.white(0.5))
            HStack(spacing: 14) {
                ForEach(Array(model.backups.enumerated()), id: \.element.id) { index, version in
                    problemButton(IPTVBackupRules.title(version, playing: model.quality), "play.tv", .problemBackup(index)) {
                        model.play(version)
                    }
                }
                if problem.isRetryable {
                    problemButton(LiveTVText.string("livetv.problem.retry", "Try again"), "arrow.clockwise", .problemRetry) {
                        model.retry()
                    }
                }
                if case .catchUp = model.mode {
                    problemButton(LiveTVText.string("livetv.player.goLive", "Go Live"), "dot.radiowaves.left.and.right",
                                  problem.isRetryable ? .problemLive : .problemRetry) {
                        model.goLive()
                    }
                }
            }
            .padding(.top, 6)
            // A row of its own: category names are long.
            if let category = model.categoryChannels {
                problemButton(LiveTVText.string("livetv.backup.category", "Other channels in \(category.name)"),
                              "list.bullet", .problemCategory) {
                    open(.category(category))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .frame(width: 900, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.88)))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
        .focusSection()
        .accessibilityElement(children: .contain)
    }

    private func problemButton(_ title: String, _ symbol: String, _ id: Control, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                Text(title).font(.liveTV(22, .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 26)
            .frame(height: 60)
        }
        .buttonStyle(LivePlayerControlStyle())
        .focused($focus, equals: id)
    }

    private var topBar: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 18) {
                    LiveTVChannelLogo(channel: model.channel, side: 72, cornerRadius: 16, monoSize: 19, holdsImage: true)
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
                // Connections in use, only while the controls are up.
                if model.controlsVisible, !connections.entries.isEmpty {
                    LiveConnectionsStatusView(entries: connections.entries, playingAccountID: model.channel.accountID)
                        .transition(.opacity)
                }
            }
            .padding(.top, 64)
            Spacer()
            if model.controlsVisible {
                VStack(alignment: .trailing, spacing: 8) {
                    LiveTicking { Text(verbatim: LiveTVGuideFormat.clock(model.now)) }
                        .font(.liveTV(30, .semibold).monospacedDigit())
                    if let sleepAt = model.sleepAt {
                        Label(LiveTVText.string("livetv.player.sleepAt", "Stops at \(LiveTVGuideFormat.clock(sleepAt))"),
                              systemImage: "moon.zzz.fill")
                            .font(.liveTV(18, .semibold))
                            .foregroundStyle(LiveTVTokens.Color.white(0.75))
                    }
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
                // The game's score, just above the title (it doesn't move the
                // scrubber or the buttons).
                .overlay(alignment: .topLeading) {
                    if case .live = model.mode, let game = sports.liveFixture(on: model.channel) {
                        SportsScoreChip(fixture: game, hideScores: sports.hideScores)
                            .fixedSize()
                            .offset(y: -76)
                            .transition(.opacity)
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

            // Resolution, HDR, frame rate, audio, and the playlist (with more
            // than one). The row keeps its height while the stream is still
            // being read, so the scrubber doesn't jump.
            LiveStreamBadgeRow(badges: model.streamBadges, provider: model.providerName)
                .frame(height: 38, alignment: .leading)
                .padding(.top, 18)
                .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: model.streamBadges)

            LiveScrubber(model: model)
                .frame(height: 30)
                .padding(.top, 28)

            LiveTicking {
                HStack {
                    HStack(spacing: 14) {
                        Text(verbatim: clockWithSeconds(model.playheadTime))
                        if case .live = model.mode, model.secondsBehindNow >= 1 {
                            Text(LiveTVText.string("livetv.player.behind", "−\(Self.mmss(model.secondsBehindNow)) behind live"))
                                .font(.liveTV(22, .medium))
                                .foregroundStyle(LiveTVTokens.Color.white(0.62))
                        }
                    }
                    Spacer()
                    Text(verbatim: rightTime)
                }
            }
            .font(.liveTV(28, .semibold).monospacedDigit())
            .padding(.top, 22)

            controls.padding(.top, 28)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 160)
        // 48 higher than before, for the pills row.
        .padding(.top, 642)
    }

    private var subtitleState: String {
        switch model.mode {
        case .live: return LiveTVText.string("livetv.player.live", "Live")
        case .catchUp: return LiveTVText.catchUp.capitalized
        }
    }

    private var rightTime: String {
        guard let p = model.programme else { return "" }
        // A replay counts down from where it is playing, not from the clock.
        let reference: Date
        if case .catchUp = model.mode { reference = model.playheadTime } else { reference = model.now }
        let left = LiveTVGuideFormat.duration(max(p.stop.timeIntervalSince(reference), 0))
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
                    unlessRevealing { model.togglePlayPause() }
                }
                LiveTicking {
                    roundButton("goforward.30", .forward, label: LiveTVText.string("livetv.player.fwd30", "Forward 30 seconds")) {
                        model.skip(by: 30)
                    }
                    .opacity(model.canSkipForward ? 1 : 0.35)
                    .disabled(!model.canSkipForward)
                }

                LiveTicking { liveButton }.padding(.leading, 8)
            }
            Spacer()
            HStack(spacing: 12) {
                roundButton(model.isFavourite ? "star.fill" : "star", .favourite,
                            label: model.isFavourite
                                ? LiveTVText.string("livetv.more.unfavourite", "Remove from Favourites")
                                : LiveTVText.string("livetv.more.favourite", "Add to Favourites")) {
                    toggleFavourite()
                }
                // Back to the channel watched before (Recent's previous entry).
                roundButton("arrow.uturn.backward", .previous,
                            label: previousLabel) {
                    model.playPrevious()
                }
                .opacity(model.previousChannel == nil ? 0.35 : 1)
                .disabled(model.previousChannel == nil)
                // Other games on now (Sports), only when there are some.
                if !sports.gamesToSwitchTo(from: model.channel).isEmpty {
                    roundButton("sportscourt.fill", .sports,
                                label: LiveTVText.string("livetv.sports.liveGames", "Live games")) { open(.sports) }
                }
                // Live match stats, one press away: only on a match it can follow.
                LiveTicking { matchStatsButton }
                if let onMultiview {
                    roundButton("square.grid.2x2", .multiview,
                                label: LiveTVText.string("livetv.player.multiview", "Multiview")) { onMultiview() }
                }
                roundButton("rectangle.split.3x1", .guide,
                            label: LiveTVText.string("livetv.player.guide", "Guide")) { open(.guide) }
                // Audio tracks, one press away (the Playback Menu has them too).
                roundButton("speaker.wave.2.fill", .audio,
                            label: LiveTVText.string("livetv.player.audioTracks", "Audio tracks")) { open(.audio) }
                roundButton("slider.horizontal.3", .menu,
                            label: LiveTVText.string("livetv.player.menu", "Playback Menu")) { open(.menu) }
                roundButton("xmark", .close, label: LiveTVText.string("livetv.player.exit", "Exit playback")) { onClose() }
            }
        }
        .focusSection()
        // Focus entering the row without a target of its own lands on Play/Pause.
        .defaultFocus($focus, .playPause)
    }

    private var previousLabel: String {
        guard let previous = model.previousChannel else {
            return LiveTVText.string("livetv.player.previous", "Previous channel")
        }
        return LiveTVText.string("livetv.player.previousTo", "Previous channel: \(previous.name)")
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

    /// The live match stats button and, above it, its small picker: Panel,
    /// Ticker, Off. Shown only on a live match stats can follow.
    @ViewBuilder
    private var matchStatsButton: some View {
        let stats = model.matchStats
        if case .live = model.mode, stats.target(channel: model.channel, programme: model.programme) != nil {
            Button { toggleStatsPicker() } label: {
                Image(systemName: stats.isOn ? "chart.bar.fill" : "chart.bar")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 66, height: 66)
            }
            .buttonStyle(LivePlayerControlStyle(border: stats.isOn ? LiveTVTokens.Color.live : nil))
            .focused($focus, equals: .matchStats)
            .accessibilityLabel(Text(LiveTVText.string("livetv.menu.matchStats", "Live match stats")))
            .overlay(alignment: .bottom) {
                if statsPickerOpen {
                    matchStatsPicker.offset(y: -84)
                }
            }
        }
    }

    private var matchStatsPicker: some View {
        let stats = model.matchStats
        return VStack(spacing: 6) {
            statsChoice(LiveTVText.string("livetv.menu.matchLayoutPanel", "Panel"), "rectangle.righthalf.filled",
                        .statsPanel, selected: stats.isOn && stats.layout == .panel) { setMatchStats(.panel) }
            statsChoice(LiveTVText.string("livetv.menu.matchLayoutTicker", "Ticker"), "rectangle.bottomhalf.filled",
                        .statsTicker, selected: stats.isOn && stats.layout == .ticker) { setMatchStats(.ticker) }
            statsChoice(LiveTVText.string("livetv.menu.off", "Off"), "xmark", .statsOff, selected: !stats.isOn) {
                setMatchStats(nil)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
        .fixedSize()
        .focusSection()
    }

    private func statsChoice(_ title: String, _ symbol: String, _ id: Control, selected: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).frame(width: 26)
                Text(title).font(.liveTV(22, .semibold))
                Spacer(minLength: 24)
                Image(systemName: "checkmark").font(.system(size: 18, weight: .bold)).opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 20)
            .frame(width: 240, height: 56)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.03, selected: false, themed: false))
        .focused($focus, equals: id)
    }

    private static let statsPickerControls: Set<Control> = [.matchStats, .statsPanel, .statsTicker, .statsOff]

    /// The stats picker closes once focus leaves it; any move restarts the
    /// controls' countdown.
    private func focusChanged(to new: Control?) {
        if statsPickerOpen, !(new.map { Self.statsPickerControls.contains($0) } ?? false) {
            statsPickerOpen = false
        }
        scheduleHide()
    }

    /// Focus to a control that appears (or stays) in this same update, once
    /// it exists. `moveFocus` only brings focus back from the catcher.
    private func focusSoon(_ target: Control) {
        Task { @MainActor in
            await Task.yield()
            focus = target
        }
    }

    /// Opens the picker on the current choice, or closes it.
    private func toggleStatsPicker() {
        statsPickerOpen.toggle()
        guard statsPickerOpen else { return }
        let stats = model.matchStats
        focusSoon(!stats.isOn ? .statsOff : (stats.layout == .panel ? .statsPanel : .statsTicker))
    }

    /// Panel or Ticker turns the stats on in that layout; nil turns them off.
    private func setMatchStats(_ layout: LiveMatchStatsLayout?) {
        let stats = model.matchStats
        if let layout {
            stats.layout = layout
            if !stats.isOn { stats.turnOn(channel: model.channel, programme: model.programme) }
        } else if stats.isOn {
            stats.turnOff()
        }
        statsPickerOpen = false
        focusSoon(.matchStats)
        scheduleHide()
    }

    /// Adds the playing channel to its account's Favourites, or takes it
    /// out. Through the guide when it shows that account, so its star and
    /// its Favourites count change with it.
    private func toggleFavourite() {
        let channel = model.channel
        let add = !model.isFavourite
        if let guideModel, guideModel.source.accountID == channel.accountID {
            if guideModel.isFavourite(channel) != add { guideModel.toggleFavourite(channel) }
        } else {
            LiveTVAccountStore.shared.setFavourite(channel.streamID, add, accountID: channel.accountID)
        }
        model.refreshFavourite()
        flash(add ? LiveTVText.string("livetv.player.favouriteAdded", "Added to Favourites")
                  : LiveTVText.string("livetv.player.favouriteRemoved", "Removed from Favourites"))
    }

    /// "Watch" on a reminder: tune to its channel here.
    private func watch(_ reminder: LiveTVReminder) {
        LiveTVReminders.shared.dismissDue()
        Task {
            guard let channel = (try? await IPTVStore.shared.channels(
                accountID: reminder.accountID, streamIDs: [reminder.streamID]))?.first else { return }
            let lineup = model.lineup.contains { $0.streamID == channel.streamID } ? model.lineup : []
            model.switchTo(channel, lineup: lineup)
        }
    }

    // MARK: Banner, notices

    /// Shows the now/next banner for a few seconds (restarted by each zap).
    private func showBanner() {
        bannerTask?.cancel()
        bannerVisible = true
        bannerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            bannerVisible = false
        }
    }

    /// A short message at the top (a channel number that doesn't exist).
    @State private var flashMessage: String?
    /// The small Panel / Ticker / Off picker above the live match stats button.
    @State private var statsPickerOpen = false
    @State private var flashTask: Task<Void, Never>?

    private func flash(_ message: String) {
        flashTask?.cancel()
        flashMessage = message
        flashTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            flashMessage = nil
        }
    }

    /// The stream keeps buffering: two one-press fixes, or dismiss. While
    /// the controls are hidden it only says so (any press shows the controls,
    /// and with them these buttons).
    private var healthNotice: some View {
        HStack(spacing: 18) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 22, weight: .semibold))
                .foregroundStyle(LiveTVTokens.Color.warning)
            Text(LiveTVText.string("livetv.health.title", "This channel keeps buffering"))
                .font(.liveTV(22, .semibold))
            if model.controlsVisible {
                // Each button has its own focus name: untagged, focus on them
                // read as nowhere, and the player's own focus handling could
                // pull it back to the controls.
                if case .live = model.mode {
                    Button {
                        unlessRevealing { model.switchFormat() }
                    } label: {
                        Text(model.otherFormat == .mpegTS
                             ? LiveTVText.string("livetv.health.toTS", "Try MPEG-TS")
                             : LiveTVText.string("livetv.health.toHLS", "Try HLS"))
                            .font(.liveTV(20, .semibold)).padding(.horizontal, 20).frame(height: 48)
                    }
                    .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.14), foreground: .white, themed: false))
                    .focused($focus, equals: .healthFormat)
                }
                if IPTVSettings.shared.bufferSize != .large {
                    Button {
                        unlessRevealing { model.useLargerBuffer() }
                    } label: {
                        Text(LiveTVText.string("livetv.health.buffer", "Larger buffer"))
                            .font(.liveTV(20, .semibold)).padding(.horizontal, 20).frame(height: 48)
                    }
                    .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.14), foreground: .white, themed: false))
                    .focused($focus, equals: .healthBuffer)
                }
                Button {
                    unlessRevealing { model.dismissHealthWarning() }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).frame(width: 48, height: 48)
                }
                .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.14), foreground: .white, themed: false))
                .focused($focus, equals: .healthDismiss)
                .accessibilityLabel(Text(LiveTVText.string("livetv.health.dismiss", "Dismiss")))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 26)
        .frame(height: 76)
        .background(Capsule().fill(.ultraThinMaterial))
        .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 1))
        .focusSection()
    }

    private func showControls() {
        if model.controlsVisible {
            moveFocus(to: .playPause)
        } else {
            model.controlsVisible = true // focus follows in onChange
        }
        scheduleHide()
    }

    /// Seconds without a press or touch before the controls go away.
    static let hideDelay: UInt64 = 5

    /// (Re)starts the countdown. Every press, focus move and touch calls it,
    /// so the controls go only once the remote has been left alone. They stay
    /// while paused or while an overlay is open.
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: Self.hideDelay * 1_000_000_000)
            // Demo mode (no engine) keeps the controls up for screenshots.
            // Not while focus is on the buffering notice: its buttons go with the controls.
            guard !Task.isCancelled, overlay == nil, !statsPickerOpen, model.phase != .paused, model.problem == nil,
                  !isOnHealthNotice, model.engine != nil else { return }
            model.controlsVisible = false
        }
    }
}

/// Evaluates `content` in a view of its own, so what it reads from the
/// model every second (the clock, the playhead) redraws only that piece and
/// not the whole player around the video.
private struct LiveTicking<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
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
                .animation(LiveTVTokens.focusSpring, value: isFocused)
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

/// The Siri Remote's touch surface, read on the window (a touch that finds
/// no focus target never reaches SwiftUI): a finger resting on it, and
/// Up/Down swipes.
///
/// A swipe starts with a touch too, so a rest counts only once the finger
/// has stayed put for `restDelay`, or lifted again without travelling (a
/// light tap); a finger that travels is a swipe and never shows the controls.
struct LiveTVRemoteTouchCatcher: UIViewRepresentable {
    /// Up/Down swipes change channel (only while the controls are hidden).
    var swipesActive: Bool
    /// A resting finger reports (while no overlay is open).
    var restActive: Bool
    var onSwipe: (_ up: Bool) -> Void
    var onRest: (_ isRepeat: Bool) -> Void
    /// Select went down (any remote, wherever focus is), before the press
    /// reaches the focused control.
    var onSelectDown: () -> Void = {}

    func makeUIView(context: Context) -> CatcherView { CatcherView() }

    func updateUIView(_ view: CatcherView, context: Context) {
        view.swipesActive = swipesActive
        view.restActive = restActive
        view.onSwipe = onSwipe
        view.onRest = onRest
        view.onSelectDown = onSelectDown
    }

    final class CatcherView: UIView {
        var swipesActive = false
        var restActive = false
        var onSwipe: ((Bool) -> Void)?
        var onRest: ((Bool) -> Void)?
        var onSelectDown: (() -> Void)?
        private var recognizers: [UIGestureRecognizer] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizers.forEach { $0.view?.removeGestureRecognizer($0) }
            recognizers = []
            guard let window else { return }
            for direction in [UISwipeGestureRecognizer.Direction.up, .down] {
                let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
                swipe.direction = direction
                swipe.cancelsTouchesInView = false
                window.addGestureRecognizer(swipe)
                recognizers.append(swipe)
            }
            let rest = LiveTVRestingTouchRecognizer()
            rest.onRest = { [weak self] isRepeat in
                guard let self, self.restActive else { return }
                self.onRest?(isRepeat)
            }
            window.addGestureRecognizer(rest)
            recognizers.append(rest)
            let select = LiveTVSelectDownRecognizer()
            select.onDown = { [weak self] in self?.onSelectDown?() }
            window.addGestureRecognizer(select)
            recognizers.append(select)
        }

        @objc private func swiped(_ r: UISwipeGestureRecognizer) {
            guard swipesActive else { return }
            onSwipe?(r.direction == .up)
        }
    }
}

/// Reports Select going down, on the window, before the focused control
/// acts on the press (a button acts when it comes up). It never recognizes,
/// so the press still reaches the control and every other recognizer.
final class LiveTVSelectDownRecognizer: UIGestureRecognizer {
    var onDown: (() -> Void)?

    init() {
        super.init(target: nil, action: nil)
        allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
        allowedTouchTypes = []
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesBegan(presses, with: event)
        if presses.contains(where: { $0.type == .select }) { onDown?() }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesEnded(presses, with: event)
        state = .failed
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesCancelled(presses, with: event)
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

/// Reports a finger on the remote's touch surface that isn't swiping: once
/// it has been still for `restDelay`, then every `repeatInterval` while it
/// stays (so the controls stay up under a resting thumb), and on a lift
/// that never travelled. It never recognizes, so it takes no touch away
/// from focus movement, clicks or the swipe recognizers.
///
/// It used to miss rests: its timer ran only in the run loop's default
/// mode, which doesn't run while the remote is tracking a touch, and a
/// thumb's natural wobble passed its 40-point "swipe" limit.
final class LiveTVRestingTouchRecognizer: UIGestureRecognizer {
    var onRest: ((_ isRepeat: Bool) -> Void)?
    /// How long a still finger takes to count as resting.
    static let restDelay: TimeInterval = 0.2
    /// While the finger stays, it reports again this often.
    static let repeatInterval: TimeInterval = 1
    /// Travel (in the touch surface's points; a full stroke is about the
    /// screen's width) beyond which a touch is a swipe, not a rest.
    nonisolated static let swipeTravel: CGFloat = 140

    private var start: CGPoint?
    private var travelled = false
    private var touching = false
    private var lastReport: Date?
    /// Bumped by every new touch, so a check left over from an earlier one
    /// does nothing.
    private var generation = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
    }

    /// Pure decision, for tests: whether movement this far is a swipe.
    nonisolated static func isSwipe(from start: CGPoint, to point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) > swipeTravel
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first else { return }
        generation += 1
        start = touch.location(in: nil)
        travelled = false
        touching = true
        lastReport = nil
        check(after: Self.restDelay)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = touches.first, let start, !travelled else { return }
        if Self.isSwipe(from: start, to: touch.location(in: nil)) { travelled = true }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        // A tap or a short rest that lifted before the delay still counts.
        if !travelled, lastReport == nil { report(isRepeat: false) }
        finish()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        finish()
    }

    override func reset() {
        super.reset()
        start = nil
        travelled = false
        touching = false
        lastReport = nil
        generation += 1
    }

    private func finish() {
        touching = false
        generation += 1
        state = .failed
    }

    /// On the main queue, which runs while a touch is being tracked (a
    /// default-mode `Timer` doesn't).
    private func check(after delay: TimeInterval) {
        let expected = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == expected, self.touching, !self.travelled else { return }
                self.report(isRepeat: self.lastReport != nil)
                self.check(after: Self.repeatInterval)
            }
        }
    }

    private func report(isRepeat: Bool) {
        lastReport = Date()
        onRest?(isRepeat)
    }
}
#endif
