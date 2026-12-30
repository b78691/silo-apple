#if os(tvOS)
import SwiftUI

/// The Live TV guide (designs 01 and 02).
///
/// Sidebar mode: the Categories sidebar has focus and the grid sits pushed
/// right at 50% opacity. Moving right into a programme switches to grid
/// mode: the sidebar slides out, the grid slides back to x = 88 at full
/// opacity, and a "‹ {category} · {n} channels" pill takes the sidebar
/// header's place. Left from the first column, or Menu/Back, brings the
/// sidebar back.
struct IPTVGuideView: View {
    @Bindable var model: LiveTVGuideModel
    /// The shell's content hand-down token: focus the sidebar when it changes.
    var focusRequest: Int = 0
    /// Shown over the playing video (the player's Guide / Channels buttons):
    /// the background lets the picture show through.
    var isOverlay: Bool = false
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?
    var onOpenSettings: () -> Void = {}
    /// The Sports hub (nil: no button, as in the player's overlay).
    var onOpenSports: (() -> Void)? = nil
    /// Every account: with two or more, the toolbar offers a switcher.
    var accounts: [LiveTVAccount] = []
    var onSwitchAccount: ((String) -> Void)?
    /// An account was renamed or made default (the switcher's hold card).
    var onAccountsChanged: (() -> Void)? = nil
    var onWatch: (IPTVChannel, LiveTVProgramme?, _ fromStart: Bool) -> Void = { _, _, _ in }
    /// Something covers the guide (the full-screen player): the preview stops.
    var isCovered: Bool = false
    /// "Add to Multiview" (nil: not offered, as in the player's overlay).
    var onMultiview: ((IPTVChannel) -> Void)? = nil

    @FocusState private var focus: LiveTVGuideFocus?
    @State private var showMore = false
    /// The background glow's channel: follows the hero once focus rests, so
    /// scrolling doesn't redraw a full-screen gradient on every step.
    @State private var glowChannel: IPTVChannel?
    @State private var glowTask: Task<Void, Never>?
    @State private var showAccounts = false
    @State private var showFilter = false
    @State private var showSearch = false
    @State private var showReminders = false
    /// Played once the cover that chose it (Search, Catch-up) has closed:
    /// presenting the player while another cover is still going away fails.
    @State private var pendingWatch: (channel: IPTVChannel, programme: LiveTVProgramme?, fromStart: Bool)?
    @State private var catchUpChannel: IPTVChannel?
    @State private var renameChannel: IPTVChannel?
    @State private var groupChannel: IPTVChannel?
    @State private var newGroupChannel: IPTVChannel?
    /// A locked group waiting for the parental PIN.
    @State private var pinCategory: LiveTVGuideCategory?
    /// The programme Select was held on: its menu is open.
    @State private var held: HeldProgramme?
    /// The category Select was held on: Reorder / Rename is open.
    @State private var editingCategory: LiveTVGuideCategory?
    /// A locked category held: the PIN comes first.
    @State private var pinForEdit: LiveTVGuideCategory?
    /// A channel's hold card (a channel, or a group's Reorder Channels).
    @State private var channelEdit: LiveTVChannelEditorRequest?
    /// Add to Multiview from Search: once Search has gone.
    @State private var pendingMultiview: IPTVChannel?
    /// A short confirmation at the bottom ("Added to Favourites").
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?

    /// A focus move that waits for its target to be enabled (see `moveFocus`).
    @State private var focusTask: Task<Void, Never>?
    /// Puts focus back when it has gone nowhere (see `rescueFocus`).
    @State private var rescueTask: Task<Void, Never>?
    /// Where focus last was, for `rescueFocus`.
    @State private var lastFocus: LiveTVGuideFocus?
    /// The programme focus was last on: Down from the toolbar goes back to it.
    @State private var lastCell: LiveTVGuideCellID?
    /// `isTopMenuFocused` and `isCovered` as they are now, for the tasks
    /// above (a task holds a copy of the view, with the values it had).
    @State private var live = LiveFlags()
    struct LiveFlags: Equatable { var topMenu = false; var covered = false }

    /// Moves focus to `target`, trying again until it lands.
    ///
    /// A target that is being switched on in the same update (the groups
    /// list as the guide goes back to it, a row that has just been drawn)
    /// can refuse focus on the first try, which left focus where it was:
    /// Back had to be pressed twice to reach the groups. It tries again for
    /// about a second, and stops as soon as focus is on that kind of item
    /// (the user may already have moved on from it).
    ///
    /// Focus can also stay on a button that was switched off in the same
    /// update: Back on the ‹ group button hides and disables it as the
    /// groups come back, and focus stayed on the invisible button. Nothing
    /// looked focused, and Down then went from there to the top of the
    /// groups. A focus still on a switched-off item is let go of first.
    private func moveFocus(to target: LiveTVGuideFocus) {
        focusTask?.cancel()
        focus = target
        focusTask = Task { @MainActor in
            for wait in [0, 40, 100, 200, 350, 600] as [UInt64] {
                if wait == 0 { await Task.yield() } else { try? await Task.sleep(nanoseconds: wait * 1_000_000) }
                guard !Task.isCancelled, !live.topMenu else { return }
                if let focus, Self.sameKind(focus, target) { return }
                // Only a disabled item is let go of first. A programme cell
                // never is (it stays focusable behind the groups): letting go
                // of one handed focus back to the engine, which put it on
                // another programme.
                if let current = focus, isDisabled(current) {
                    focus = nil
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                }
                focus = target
            }
            // Out of tries without landing on the groups: let go of their
            // hold, and if focus sits on a programme, the grid comes back
            // (otherwise the groups stayed up with focus on a programme).
            guard case .category = target else { return }
            // The last try's result shows a moment later.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            if let focus, Self.sameKind(focus, target) { return }
            model.endSidebarHold()
            if let focus { model.focusMoved(to: focus) }
        }
    }

    /// An item that can't hold focus in the current mode: the ‹ group button
    /// outside the grid, a programme or channel row outside the grid, a
    /// group while the grid is up.
    private func isSwitchedOff(_ item: LiveTVGuideFocus) -> Bool {
        switch item {
        case .toolbar("crumb"), .cell, .channel: return !isGrid
        case .category: return isGrid
        default: return false
        }
    }

    /// An item switched off with `.disabled` in the current mode: the ‹ group
    /// button and the channel column outside the grid, a group in the grid.
    private func isDisabled(_ item: LiveTVGuideFocus) -> Bool {
        if case .cell = item { return false }
        return isSwitchedOff(item)
    }

    nonisolated static func sameKind(_ a: LiveTVGuideFocus, _ b: LiveTVGuideFocus) -> Bool {
        switch (a, b) {
        case (.category, .category), (.channel, .channel), (.cell, .cell), (.toolbar, .toolbar), (.hero, .hero): return true
        default: return false
        }
    }

    /// Back, or the ‹ group button: the groups list, on the selected group.
    ///
    /// The model holds the groups up while focus gets there
    /// (`LiveTVGuideModel.showSidebar`): focus dropped on a programme on the
    /// way used to switch the grid straight back on, and Back stayed stuck.
    private func showGroups() {
        model.showSidebar()
        guard let id = model.selectedCategoryID ?? model.categories.first?.id else { return }
        moveFocus(to: .category(id))
    }

    /// Nothing over the guide that holds focus of its own.
    private var ownsFocus: Bool {
        !live.covered && !live.topMenu && scenePhase == .active && held == nil && !showMore && !showFilter
            && !showAccounts && !showSearch && catchUpChannel == nil && renameChannel == nil && groupChannel == nil
            && newGroupChannel == nil && pinCategory == nil && LiveTVReminders.shared.due == nil && !showReminders
    }

    /// Focus went nowhere (a row it was on was redrawn away, a button it was
    /// on was switched off): after a moment, if it is still nowhere and
    /// nothing else has it, it goes back to where it was, or to the group or
    /// the programme on now.
    private func rescueFocus() {
        rescueTask?.cancel()
        rescueTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, focus == nil, ownsFocus else { return }
            let fallback: LiveTVGuideFocus
            if isGrid, let channel = model.heroChannel ?? model.channels.first {
                fallback = .cell(model.entryCell(on: channel))
            } else {
                fallback = .category(model.selectedCategoryID ?? model.categories.first?.id ?? "")
            }
            // Not back to something that has been switched off since (the
            // ‹ group button once the groups are up).
            focus = lastFocus.flatMap { isSwitchedOff($0) ? nil : $0 } ?? fallback
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, focus == nil, ownsFocus else { return }
            moveFocus(to: fallback)
        }
    }

    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    struct HeldProgramme {
        var channel: IPTVChannel
        var programme: LiveTVProgramme?
    }
    private let monitor = LiveTVSyncMonitor.shared
    /// The preview tile's live picture (not in the player's overlay, which
    /// has the real picture behind it).
    @State private var preview = LiveTVGuidePreview()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias G = LiveTVTokens.Guide

    private var isGrid: Bool { model.mode == .grid }

    /// The channel the preview tile plays: the hero's, while the guide is on
    /// screen and nothing covers it.
    private var previewChannel: IPTVChannel? {
        guard !isOverlay, !isCovered, scenePhase == .active, !showSearch, !showReminders, catchUpChannel == nil,
              renameChannel == nil, newGroupChannel == nil, pinCategory == nil
        else { return nil }
        return model.heroChannel
    }

    /// Holding Select opens the programme's menu: only with a programme
    /// focused and nothing else open over the guide.
    private var holdOpensMenu: Bool {
        guard case .cell = focus, !isCovered, !isTopMenuFocused, scenePhase == .active, held == nil, !showMore,
              !showSearch, catchUpChannel == nil, renameChannel == nil, groupChannel == nil,
              newGroupChannel == nil, pinCategory == nil
        else { return false }
        return true
    }

    /// Holding Select on one of the sidebar's own groups (a provider's
    /// category or one of yours) opens Reorder / Rename.
    private var heldCategory: LiveTVGuideCategory? {
        guard case .category(let id) = focus, !isGrid, !isCovered, !isTopMenuFocused, scenePhase == .active,
              editingCategory == nil, pinForEdit == nil, pinCategory == nil, !showMore, !showSearch,
              let category = model.categories.first(where: { $0.id == id })
        else { return nil }
        switch category.kind {
        case .provider, .custom: return category
        case .favourites, .recent, .all: return nil
        }
    }

    /// Whether a hold on the focused control would open a channel's card.
    /// Read on every redraw (each focus move), so it doesn't search the
    /// channel list or build the request; `heldChannel` does, on the hold.
    private var canHoldChannel: Bool {
        guard case .channel = focus, isGrid, !isCovered, !isTopMenuFocused, scenePhase == .active,
              channelEdit == nil, held == nil, !showMore, !showSearch
        else { return false }
        return true
    }

    /// Holding Select on a channel's number, logo or name opens its card.
    private var heldChannel: LiveTVChannelEditorRequest? {
        guard canHoldChannel, case .channel(let id) = focus,
              let channel = model.channels.first(where: { $0.streamID == id }),
              let category = model.selectedCategory
        else { return nil }
        return LiveTVChannelEditorRequest(accountID: model.source.accountID, context: .guide(category),
                                          channel: channel, channels: model.channels)
    }

    private func openHold() {
        if let category = heldCategory {
            if category.isLocked { pinForEdit = category } else { editingCategory = category }
        } else if let request = heldChannel {
            channelEdit = request
        } else {
            openHeldMenu()
        }
    }

    private func searchView() -> LiveTVSearchView {
        LiveTVSearchView(
            source: model.source,
            onPlay: { channel, programme, fromStart in
                pendingWatch = (channel, programme, fromStart)
                showSearch = false
            },
            onClose: { showSearch = false },
            canMultiview: onMultiview != nil,
            onMultiview: { channel in
                pendingMultiview = channel
                showSearch = false
            },
            onChanged: { Task { await model.reload() } }
        )
    }

    /// A choice on a channel's card, once the card has gone.
    private func channelAction(_ action: LiveTVChannelEditAction, _ channel: IPTVChannel) {
        switch action {
        case .watch: onWatch(channel, nil, false)
        case .rename: renameChannel = channel
        case .favourite: model.toggleFavourite(channel)
        case .addToGroup: groupChannel = channel
        case .hide: Task { await model.hide(channel) }
        case .multiview: onMultiview?(channel)
        }
    }

    /// A group's Reorder Channels: its channel card opens on "pick one".
    private func reorderChannels(of category: LiveTVGuideCategory) {
        Task {
            let channels = await model.source.channels(in: category)
            guard !channels.isEmpty else { return }
            channelEdit = LiveTVChannelEditorRequest(accountID: model.source.accountID, context: .guide(category),
                                                     channel: nil, channels: channels)
        }
    }

    /// Back from Reorder / Rename: the sidebar shows the new order and
    /// names, and focus is on the category again.
    private func categoryEditClosed(_ category: LiveTVGuideCategory, changed: Bool) {
        editingCategory = nil
        Task {
            if changed { await model.reload() }
            moveFocus(to: .category(category.id))
        }
    }

    /// The menu for the focused programme (or the empty row's channel).
    private func openHeldMenu() {
        guard case .cell(let id) = focus,
              let channel = model.channels.first(where: { $0.streamID == id.streamID })
        else { return }
        let programme = model.programmes(for: channel).first { $0.start == id.start }
        held = HeldProgramme(channel: channel, programme: programme)
    }

    private var previewKey: String {
        previewChannel.map { "\($0.accountID)#\($0.streamID)" } ?? ""
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            hero
            toolbar
            sidebar
            grid
            emptyState
            fades
            syncToast
            if !isOverlay { versionLabel }
            if let notice {
                Label(notice, systemImage: "star.fill")
                    .font(.liveTV(22, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 28)
                    .frame(height: 64)
                    .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.9)))
                    .shadow(color: .black.opacity(0.4), radius: 16, y: 10)
                    .padding(.bottom, 70)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            LiveTVSelectHoldCatcher(isActive: holdOpensMenu || heldCategory != nil || canHoldChannel, onHold: openHold)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: notice)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: monitor.activity(model.source.accountID) != nil)
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : LiveTVTokens.ease(LiveTVTokens.sidebarDuration), value: model.mode)
        .onChange(of: focus) { _, new in
            model.focusMoved(to: new)
            if case .cell(let id)? = new { lastCell = id }
            if let new { lastFocus = new; rescueTask?.cancel() } else { rescueFocus() }
        }
        .onChange(of: previewKey) { _, _ in preview.show(previewChannel) }
        .onAppear {
            preview.show(previewChannel)
            live = LiveFlags(topMenu: isTopMenuFocused, covered: isCovered)
        }
        .onChange(of: LiveFlags(topMenu: isTopMenuFocused, covered: isCovered)) { _, flags in
            live = flags
            if flags.topMenu || flags.covered { focusTask?.cancel(); rescueTask?.cancel() }
        }
        .onDisappear {
            preview.stop(releasingEngine: true)
            focusTask?.cancel()
            rescueTask?.cancel()
            glowTask?.cancel()
        }
        .onChange(of: model.focusRequest) { _, request in
            // Never pull focus out of the top bar.
            guard let request, !isTopMenuFocused else { return }
            moveFocus(to: request.target)
        }
        .modifier(LiveTVCategoryEditing(accountID: model.source.accountID, categories: model.categories,
                                        editing: $editingCategory, pinForEdit: $pinForEdit,
                                        onClosed: categoryEditClosed, onReorderChannels: reorderChannels(of:)))
        .modifier(LiveTVChannelEditing(request: $channelEdit, isFavourite: { model.isFavourite($0) },
                                       canMultiview: onMultiview != nil, onAction: channelAction,
                                       onClosed: { changed in if changed { Task { await model.reload() } } }))
        .fullScreenCover(item: $pinCategory) { category in
            LiveTVPINView(mode: .verify) { unlocked in
                pinCategory = nil
                if unlocked { Task { await model.unlock(category) } }
            }
        }
        .fullScreenCover(isPresented: $showSearch, onDismiss: playPending) {
            searchView()
        }
        .fullScreenCover(item: $catchUpChannel, onDismiss: playPending) { channel in
            LiveTVCatchUpView(channel: channel, source: model.source, onPlay: { programme in
                pendingWatch = (channel, programme, true)
                catchUpChannel = nil
            }, onClose: { catchUpChannel = nil })
        }
        .fullScreenCover(item: $renameChannel) { channel in
            LiveTVTextEntryView(
                title: LiveTVText.string("livetv.rename.title", "Rename channel"),
                prompt: LiveTVChannelStyle.displayName(channel.name),
                initial: channel.name,
                note: LiveTVText.string("livetv.rename.note", "Leave it empty to use the provider's name.")
            ) { name in
                renameChannel = nil
                if let name { Task { await model.rename(channel, to: name) } }
            }
        }
        .fullScreenCover(item: $newGroupChannel) { channel in
            LiveTVTextEntryView(title: LiveTVText.string("livetv.group.newTitle", "New group"),
                                prompt: LiveTVText.string("livetv.group.namePrompt", "Football, Kids, News…")) { name in
                newGroupChannel = nil
                if let name, !name.isEmpty { Task { await model.addToNewGroup(channel, named: name) } }
            }
        }
        // Select held on a programme (see `LiveTVSelectHoldCatcher`).
        .confirmationDialog(held.map { LiveTVChannelStyle.displayName($0.channel.name) } ?? "",
                            isPresented: Binding(get: { held != nil }, set: { if !$0 { held = nil } }),
                            titleVisibility: .visible, presenting: held) { target in
            channelActions(target.channel, target.programme)
        }
        .confirmationDialog(LiveTVText.string("livetv.more.addToGroup", "Add to a group…"),
                            isPresented: Binding(get: { groupChannel != nil }, set: { if !$0 { groupChannel = nil } }),
                            titleVisibility: .visible, presenting: groupChannel) { channel in
            ForEach(model.customGroups()) { group in
                Button(group.name) { Task { await model.add(channel, toGroup: group.id) } }
            }
            Button(LiveTVText.string("livetv.group.new", "New group…")) { newGroupChannel = channel }
        }
        // Play/Pause: the preview tile's channel goes full screen, live.
        .onPlayPauseCommand { playPreviewFullScreen() }
        .onExitCommand {
            LiveTVCrashRecorder.note("Back pressed")
            // Back from a programme goes straight up to the toolbar (Sports,
            // Search, the filter, the day, Settings), however far down the
            // guide is: walking Up row by row took ages. From the toolbar or
            // the hero, Back goes to the groups; from the groups, to the top
            // bar. Over the player, Back still heads out (groups, then away).
            if !isOverlay, isGrid, case .cell = focus {
                moveFocus(to: .toolbar("crumb"))
            } else if isGrid || !Self.isCategory(focus) {
                showGroups()
            } else {
                onTopMenuFocusRequest?()
            }
        }
        .task {
            // The now-line and progress bars move every 30 s (local only).
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                model.tick()
            }
        }
        .task(id: focusRequest) {
            // Entering from the top bar lands on the selected category.
            guard !isTopMenuFocused else { return }
            await Task.yield()
            guard !Task.isCancelled, !isTopMenuFocused else { return }
            showGroups()
        }
    }

    /// Play/Pause on the remote: whatever the preview tile is playing plays
    /// full screen. Not over the player (its own overlay has the picture
    /// already) or while a menu or another screen is up.
    private func playPreviewFullScreen() {
        guard !isOverlay, ownsFocus, let channel = previewChannel else { return }
        onWatch(channel, nil, false)
    }

    nonisolated static func isCategory(_ focus: LiveTVGuideFocus?) -> Bool {
        if case .category = focus { return true }
        return false
    }

    // MARK: Background

    private var background: some View {
        ZStack {
            // Over the player the picture behind is hidden while the guide is
            // up (LivePlayerView), so the guide is opaque there too.
            LiveTVTokens.backgroundGradient
            // Radial glow 900×560 at (80%, 22%) in the focused channel's tint,
            // once focus rests (see `glowChannel`). Not over the player:
            // there every frame of the guide costs the most.
            if !isOverlay {
                RadialGradient(
                    colors: [(glowChannel.map(LiveTVChannelStyle.tint(for:)) ?? .clear).opacity(0.33), .clear],
                    center: UnitPoint(x: 0.8, y: 0.22), startRadius: 0, endRadius: 560 * 0.7
                )
                .scaleEffect(x: 900.0 / 560.0, y: 1, anchor: UnitPoint(x: 0.8, y: 0.22))
                .animation(LiveTVTokens.ease(LiveTVTokens.glowDuration), value: glowChannel?.streamID)
            }
        }
        .frame(width: 1920, height: 1080)
        .allowsHitTesting(false)
        .onAppear { glowChannel = model.heroChannel }
        .onChange(of: model.heroChannel?.streamID) { _, _ in
            glowTask?.cancel()
            glowTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                glowChannel = model.heroChannel
            }
        }
    }

    // MARK: Hero

    private var heroView: IPTVGuideHero {
        IPTVGuideHero(model: model, focus: $focus, livePreview: isOverlay ? nil : preview) { channel, programme, fromStart in
            onWatch(channel, programme, fromStart)
        }
    }

    private var hero: some View {
        ZStack(alignment: .topLeading) {
            heroView
                .padding(.horizontal, G.pageMargin)
                .frame(width: 1920)
                .padding(.top, G.heroTop)
            // Watch Live, Start Over, ★, ⋯ as a full-width focus section, so
            // Up from any toolbar button (even those under the preview tile)
            // lands on them.
            heroView.actionsRow { showMore = true }
                .padding(.horizontal, G.pageMargin)
                .frame(width: 1920, height: 64, alignment: .leading)
                .contentShape(Rectangle())
                .focusSection()
                // The page's top edge: Up goes to the Live TV tab itself. Left
                // to the focus engine, it went to whichever tab was straight
                // above (Series), which opened that tab's menu over the guide.
                .onMoveCommand { direction in
                    if direction == .up, !isOverlay { onTopMenuFocusRequest?() }
                }
                .padding(.top, G.heroTop + G.heroHeight - 64)
        }
        .confirmationDialog(LiveTVText.more, isPresented: $showMore) {
            if let channel = model.heroChannel {
                channelActions(channel, model.heroProgramme)
            }
            Button(LiveTVText.jumpToNow) { Task { await model.jumpToNow() } }
            if !isOverlay {
                Button(LiveTVText.string("livetv.more.refresh", "Refresh Channels & Guide")) {
                    // Runs in the background; the toolbar shows its progress and
                    // the guide redraws when new data lands.
                    let accountID = model.source.accountID
                    Task { await LiveTVSyncService.shared.refreshNow(accountID: accountID) }
                }
                Button(LiveTVText.string("livetv.reminders.title", "Reminders")) { showReminders = true }
                Button(LiveTVText.settings) { onOpenSettings() }
            }
        }
        .fullScreenCover(isPresented: $showReminders) {
            IPTVRemindersView { showReminders = false }
        }
    }

    /// "Remind me every time" for a programme's title on its channel.
    private func seriesButton(_ channel: IPTVChannel, _ programme: LiveTVProgramme) -> some View {
        let isSet = LiveTVReminders.shared.isSeriesSet(channel: channel, programme: programme)
        return Button(isSet ? LiveTVText.string("livetv.more.stopSeries", "Stop reminding me every time")
                      : LiveTVText.string("livetv.more.remindSeries", "Remind me every time")) {
            LiveTVReminders.shared.toggleSeries(channel: channel, programme: programme)
            showNotice(isSet ? LiveTVText.string("livetv.reminders.stopped", "Reminders stopped")
                       : LiveTVText.string("livetv.reminders.seriesSet", "You'll be reminded every time it's on this channel"))
            Task { await LiveTVReminders.shared.refresh() }
        }
    }

    /// What can be done with a channel (and the programme picked on it): the
    /// ⋯ menu, and the menu that pressing and holding Select on a channel
    /// or programme opens.
    @ViewBuilder
    private func channelActions(_ channel: IPTVChannel, _ programme: LiveTVProgramme?) -> some View {
        Button(model.isFavourite(channel)
               ? LiveTVText.string("livetv.more.unfavourite", "Remove from Favourites")
               : LiveTVText.string("livetv.more.favourite", "Add to Favourites")) {
            // Read when pressed, not when the menu was built.
            let adding = !model.isFavourite(channel)
            model.toggleFavourite(channel)
            showNotice(adding ? LiveTVText.string("livetv.player.favouriteAdded", "Added to Favourites")
                       : LiveTVText.string("livetv.player.favouriteRemoved", "Removed from Favourites"))
        }
        if !isOverlay, let onMultiview {
            Button(LiveTVText.string("livetv.more.multiview", "Add to Multiview")) { onMultiview(channel) }
        }
        if let programme, programme.start > model.now {
            let reminded = LiveTVReminders.shared.isSet(accountID: channel.accountID, streamID: channel.streamID,
                                                         start: programme.start)
            Button(reminded ? LiveTVText.string("livetv.more.cancelReminder", "Cancel reminder")
                   : LiveTVText.string("livetv.more.remind", "Remind me")) {
                LiveTVReminders.shared.toggle(channel: channel, programme: programme)
                showNotice(reminded ? LiveTVText.string("livetv.reminders.cancelled", "Reminder cancelled")
                           : LiveTVText.string("livetv.reminders.set", "Reminder set. See them all under ⋯"))
            }
        }
        if let programme { seriesButton(channel, programme) }
        if channel.hasArchive, IPTVSettings.shared.catchUpEnabled, !isOverlay {
            Button(LiveTVText.string("livetv.more.catchUp", "Catch-up on this channel")) { catchUpChannel = channel }
        }
        if !isOverlay {
            Button(LiveTVText.string("livetv.more.addToGroup", "Add to a group…")) { groupChannel = channel }
            Button(LiveTVText.string("livetv.more.rename", "Rename channel")) { renameChannel = channel }
            Button(LiveTVText.string("livetv.more.hide", "Hide channel"), role: .destructive) {
                Task { await model.hide(channel) }
            }
        }
    }

    // MARK: Toolbar

    /// The toolbar's pills, a touch smaller than elsewhere: with Sports,
    /// Search, the filter, Jump to Now, the day and two icons it ran past the
    /// right edge.
    static let toolbarFont: Font = .liveTV(19, .medium)
    static let toolbarPadding: CGFloat = 20

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button {
                showGroups()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .bold))
                    Text(model.selectedCategory?.name ?? "").fontWeight(.semibold)
                    Text(LiveTVText.channelCount(model.selectedCategory?.count ?? model.channels.count))
                        .opacity(0.58)
                }
                .font(.liveTV(21))
                .padding(.leading, 16)
                .padding(.trailing, 24)
                .frame(height: G.toolbarHeight)
            }
            .buttonStyle(LiveTVFocusStyle(foreground: .white))
            .focused($focus, equals: .toolbar("crumb"))
            .lineLimit(1)
            // With a sync running and two accounts the toolbar is full: the
            // group name gives way first, then the sync text.
            .layoutPriority(-2)
            .opacity(isGrid ? 1 : 0)
            .padding(.leading, isGrid ? 0 : -24)
            .disabled(!isGrid)

            Spacer()

            // (A sync's progress is a toast in the corner, `syncToast`: in
            // the toolbar it pushed the buttons along as it came and went.)
            if let notice = model.accountNotice {
                noticePill(notice)
            }

            if showsAccountSwitcher {
                accountSwitcher
            }

            if !isOverlay, let onOpenSports {
                Button(action: onOpenSports) {
                    LiveTVPillLabel(systemImage: "sportscourt.fill", title: LiveTVText.string("livetv.sports.title", "Sports"),
                                    font: Self.toolbarFont, horizontalPadding: Self.toolbarPadding)
                }
                .buttonStyle(LiveTVFocusStyle())
                .focused($focus, equals: .toolbar("sports"))
            }

            if !isOverlay {
                Button { showSearch = true } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: G.toolbarHeight, height: G.toolbarHeight)
                }
                .buttonStyle(LiveTVFocusStyle(foreground: .white))
                .focused($focus, equals: .toolbar("search"))
                .accessibilityLabel(Text(LiveTVText.string("livetv.guide.search", "Search")))
            }

            filterButton

            Button {
                Task { await model.jumpToNow() }
            } label: {
                LiveTVPillLabel(systemImage: "clock", title: LiveTVText.jumpToNow,
                                font: Self.toolbarFont, horizontalPadding: Self.toolbarPadding)
            }
            .buttonStyle(LiveTVFocusStyle())
            .focused($focus, equals: .toolbar("now"))

            dayPager
                // Never squeezed or pushed off: the group name gives way first.
                .fixedSize()
                .layoutPriority(1)

            // The ⋯ menu for the channel in the hero, one press Up from the guide.
            Button { showMore = true } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 22, weight: .bold))
                    .frame(width: G.toolbarHeight, height: G.toolbarHeight)
            }
            .buttonStyle(LiveTVFocusStyle(foreground: .white))
            .focused($focus, equals: .toolbar("more"))
            .accessibilityLabel(LiveTVText.more)
            .disabled(model.heroChannel == nil)

            // Live TV Settings, always one press Up from the guide.
            if !isOverlay {
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .frame(width: G.toolbarHeight, height: G.toolbarHeight)
                }
                .buttonStyle(LiveTVFocusStyle(foreground: .white))
                .focused($focus, equals: .toolbar("settings"))
                .accessibilityLabel(LiveTVText.settings)
            }
        }
        .padding(.horizontal, G.pageMargin)
        .frame(width: 1920, height: G.toolbarHeight)
        .padding(.top, G.toolbarTop)
        .focusSection()
        // Up from the toolbar always reaches the hero's buttons (Watch, ★, ⋯),
        // even where the focus engine finds nothing straight above. Down goes
        // back to the programme focus came from (Back brought it up here),
        // not the first row in view.
        .onMoveCommand { direction in
            switch direction {
            case .up: focus = .hero("primary")
            case .down:
                if isGrid, let lastCell { moveFocus(to: .cell(lastCell)) }
            default: break
            }
        }
    }

    private var dayPager: some View {
        HStack(spacing: 4) {
            Button { Task { await model.shiftDay(by: -1) } } label: {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold)).frame(width: 40, height: 40)
            }
            .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: .white))
            .focused($focus, equals: .toolbar("prevDay"))
            .accessibilityLabel(LiveTVText.previousDay)

            LiveTVGuideDayLabel(model: model).padding(.horizontal, 8)

            Button { Task { await model.shiftDay(by: 1) } } label: {
                Image(systemName: "chevron.right").font(.system(size: 17, weight: .bold)).frame(width: 40, height: 40)
            }
            .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: .white))
            .focused($focus, equals: .toolbar("nextDay"))
            .accessibilityLabel(LiveTVText.nextDay)
        }
        .padding(.horizontal, 6)
        .frame(height: G.toolbarHeight)
        .background(Capsule().fill(LiveTVTokens.Color.white(0.07)))
    }

    // MARK: Sidebar

    private var sidebar: some View {
        LiveTVCategoriesSidebar(model: model, focus: $focus, isActive: !isGrid) { pinCategory = $0 }
            .equatable()
            .frame(height: 1080 - G.toolbarTop, alignment: .top)
            // translateX(-112%) + fade when the grid takes over.
            .offset(x: isGrid ? -G.sidebarWidth * 1.12 : 0)
            .opacity(isGrid ? 0 : 1)
            .padding(.leading, G.pageMargin)
            .padding(.top, G.toolbarTop)
            .zIndex(9)
    }

    private func playPending() {
        if let channel = pendingMultiview {
            pendingMultiview = nil
            onMultiview?(channel)
            return
        }
        guard let pending = pendingWatch else { return }
        pendingWatch = nil
        onWatch(pending.channel, pending.programme, pending.fromStart)
    }

    // MARK: Toolbar extras

    /// Expiry warning for the account (amber; red once expired).
    private func noticePill(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.liveTV(19, .semibold))
            .foregroundStyle(text == LiveTVText.string("livetv.notice.expired", "Account expired")
                             ? LiveTVTokens.Color.destructiveText : LiveTVTokens.Color.warning)
            .padding(.horizontal, 18)
            .frame(height: G.toolbarHeight)
            .background(Capsule().fill(LiveTVTokens.Color.white(0.07)))
    }

    /// The On now filter: all channels, or those airing a genre now.
    private var filterButton: some View {
        Button { showFilter = true } label: {
            LiveTVPillLabel(systemImage: model.genreFilter == nil
                            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill",
                            title: model.genreFilter.map(LiveTVGenreStyle.name) ?? LiveTVText.string("livetv.filter.all", "All"),
                            font: Self.toolbarFont, horizontalPadding: Self.toolbarPadding)
        }
        .buttonStyle(LiveTVFocusStyle())
        .focused($focus, equals: .toolbar("filter"))
        .confirmationDialog(LiveTVText.string("livetv.filter.title", "On now"), isPresented: $showFilter,
                            titleVisibility: .visible) {
            Button(LiveTVText.string("livetv.filter.allChannels", "All channels")) {
                Task { await model.setGenreFilter(nil) }
            }
            ForEach(LiveTVGenreStyle.filterable, id: \.self) { genre in
                Button(LiveTVGenreStyle.name(genre)) { Task { await model.setGenreFilter(genre) } }
            }
        }
    }

    // MARK: Account switcher

    private var showsAccountSwitcher: Bool { !isOverlay && accounts.count > 1 && onSwitchAccount != nil }

    private var currentAccountName: String {
        accounts.first { $0.id == model.source.accountID }?.name ?? ""
    }

    /// The account the guide shows; Select lists the others.
    private var accountSwitcher: some View {
        Button { showAccounts = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill").font(.system(size: 18, weight: .semibold))
                Text(currentAccountName).font(.liveTV(21, .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 14, weight: .bold)).opacity(0.7)
            }
            .padding(.horizontal, 22)
            .frame(height: G.toolbarHeight)
        }
        .buttonStyle(LiveTVFocusStyle(foreground: .white))
        .focused($focus, equals: .toolbar("account"))
        .accessibilityLabel(Text(LiveTVText.string("livetv.guide.switchAccount", "Switch account")))
        .accessibilityValue(Text(currentAccountName))
        .fullScreenCover(isPresented: $showAccounts) {
            LiveTVAccountSwitcher(currentID: model.source.accountID, onSwitch: { id in
                showAccounts = false
                onSwitchAccount?(id)
            }, onClose: { changed in
                showAccounts = false
                if changed { onAccountsChanged?() }
            })
            .presentationBackground(.clear)
        }
    }

    // MARK: Version

    /// The Live TV version this build is ("2.6.1", as on its GitHub release),
    /// stamped in Info.plist by the release build. Any other build says
    /// "dev" (and its commit, when CI built it).
    nonisolated static let liveTVVersion: String = {
        let stamp = (Bundle.main.object(forInfoDictionaryKey: "SiloLiveTVVersion") as? String)?
            .trimmingCharacters(in: .whitespaces)
        return stamp.flatMap { $0.isEmpty ? nil : $0 } ?? "dev"
    }()

    /// Tiny, faint, in the bottom-right corner below the sync toast: there
    /// to look up which Live TV version is installed, not to be noticed.
    private var versionLabel: some View {
        Text(verbatim: Self.liveTVVersion)
            .font(.liveTV(15, .medium).monospacedDigit())
            .foregroundStyle(LiveTVTokens.Color.white(0.32))
            .lineLimit(1)
            .padding(.trailing, G.pageMargin)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .zIndex(19)
    }

    /// "Updating channels…" / "Loading TV guide · 40%" while a sync runs: a
    /// toast in the bottom-right corner, over the guide and outside its
    /// layout, so nothing moves when it comes and goes. Only its arrival and
    /// departure fade; the figures change in place, without a cross-fade
    /// between old and new (which made them hard to read).
    @ViewBuilder
    private var syncToast: some View {
        if let activity = monitor.activity(model.source.accountID) {
            HStack(spacing: 14) {
                ProgressView().tint(.white).scaleEffect(0.75)
                Text(activity.text)
                    .font(.liveTV(20, .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
            }
            .foregroundStyle(.white)
            .padding(.leading, 18)
            .padding(.trailing, 26)
            .frame(height: 60)
            .background(Capsule().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.92)))
            .overlay(Capsule().strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
            .padding(.trailing, G.pageMargin)
            .padding(.bottom, 56)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .transition(.opacity.combined(with: .offset(y: 24)))
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .zIndex(20)
        }
    }

    // MARK: Empty state

    /// Shown where the rows go when the selected group has none.
    @ViewBuilder
    private var emptyState: some View {
        if model.channels.isEmpty, !model.isLoading {
            let syncing = monitor.activity(model.source.accountID) != nil
            // A card in the middle of the space the rows would fill, wrapping
            // onto a second line rather than running off the edge.
            VStack(spacing: 14) {
                if syncing { ProgressView().tint(.white) }
                Text(emptyMessage(syncing: syncing))
                    .font(.liveTV(24, .medium))
                    .foregroundStyle(LiveTVTokens.Color.white(0.8))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 40)
            .padding(.vertical, 30)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LiveTVTokens.Color.white(0.06)))
            .frame(width: 1920 - G.sidebarGridLeft - G.pageMargin - G.rightFadeWidth,
                   height: 1080 - G.gridTop - G.rulerHeight - 120)
            .padding(.leading, G.sidebarGridLeft)
            .padding(.top, G.gridTop + G.rulerHeight)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }
    }

    private func emptyMessage(syncing: Bool) -> String {
        if syncing { return LiveTVText.string("livetv.empty.syncing", "Getting channels from your provider…") }
        if model.selectedCategory?.kind == .favourites {
            return LiveTVText.string("livetv.empty.favourites", "No favourites yet. Press ★ on a channel to add it.")
        }
        return LiveTVText.string("livetv.empty.none", "No channels in this group.")
    }

    // MARK: Grid

    private var grid: some View {
        let left = isGrid ? G.pageMargin : G.sidebarGridLeft
        // Equatable: the guide redraws on every focus move; the grid then
        // redraws only for what it reads itself (LiveTVEPGGrid).
        return LiveTVEPGGrid(model: model, focus: $focus, isActive: isGrid, width: 1920 - left) { channel, programme in
            // Letting go of a held Select opens the menu, never plays as well.
            guard held == nil, !LiveTVSelectHoldCatcher.justHeld() else { return }
            onWatch(channel, programme, false)
        }
        .equatable()
        .frame(height: 1080 - G.gridTop, alignment: .top)
        .opacity(isGrid ? 1 : 0.5)
        .padding(.leading, left)
        .padding(.top, G.gridTop)
        .clipped()
    }

    // MARK: Edge fades

    private var fades: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [LiveTVTokens.Color.backgroundBottom.opacity(0), LiveTVTokens.Color.backgroundBottom],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: G.rightFadeWidth, height: 1080 - 560)
                .padding(.leading, 1920 - G.rightFadeWidth)
                .padding(.top, 560)
            LinearGradient(
                stops: [.init(color: LiveTVTokens.Color.backgroundBottom.opacity(0), location: 0),
                        .init(color: LiveTVTokens.Color.backgroundBottom, location: 0.85)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(width: 1920, height: G.bottomFadeHeight)
            .padding(.top, 1080 - G.bottomFadeHeight)
            .zIndex(10)
        }
        .allowsHitTesting(false)
    }
}

/// The day under the visible part of the track: scrolling back on Today
/// reads Yesterday, then the weekday. A view of its own, so a scroll redraws
/// this and not the whole guide around it.
struct LiveTVGuideDayLabel: View {
    let model: LiveTVGuideModel

    var body: some View {
        let date = model.dayOffset == 0 ? model.visibleDate : model.anchor
        let calendar = Calendar.current
        let name: String
        if calendar.isDate(date, inSameDayAs: model.now) {
            name = LiveTVText.today
        } else if calendar.isDateInTomorrow(date) {
            name = LiveTVText.tomorrow
        } else if calendar.isDateInYesterday(date) {
            name = LiveTVText.yesterday
        } else {
            name = date.formatted(.dateTime.weekday(.wide).locale(AppLanguage.formattingLocale))
        }
        // "14 Dec": the name already says the day of the week.
        let dayText = date.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.formattingLocale))
        return (Text(name).fontWeight(.semibold)
            + Text(verbatim: " · \(dayText)").fontWeight(.regular).foregroundColor(LiveTVTokens.Color.white(0.6)))
            .font(.liveTV(19))
            .foregroundStyle(.white)
            .lineLimit(1)
    }
}
#endif
