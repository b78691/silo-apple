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
struct LiveTVGuideView: View {
    @Bindable var model: LiveTVGuideModel
    /// The shell's content hand-down token: focus the sidebar when it changes.
    var focusRequest: Int = 0
    /// Shown over the playing video (the player's Guide / Channels buttons):
    /// the background lets the picture show through.
    var isOverlay: Bool = false
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?
    var onOpenSettings: () -> Void = {}
    /// Every account: with two or more, the toolbar offers a switcher.
    var accounts: [LiveTVAccount] = []
    var onSwitchAccount: ((String) -> Void)?
    var onWatch: (LiveTVChannel, LiveTVProgramme?, _ fromStart: Bool) -> Void = { _, _, _ in }
    /// Something covers the guide (the full-screen player): the preview stops.
    var isCovered: Bool = false
    /// "Add to Multiview" (nil: not offered, as in the player's overlay).
    var onMultiview: ((LiveTVChannel) -> Void)? = nil

    @FocusState private var focus: LiveTVGuideFocus?
    @State private var showMore = false
    @State private var showAccounts = false
    @State private var showFilter = false
    @State private var showSearch = false
    /// Played once the cover that chose it (Search, Catch-up) has closed:
    /// presenting the player while another cover is still going away fails.
    @State private var pendingWatch: (channel: LiveTVChannel, programme: LiveTVProgramme?, fromStart: Bool)?
    @State private var catchUpChannel: LiveTVChannel?
    @State private var renameChannel: LiveTVChannel?
    @State private var groupChannel: LiveTVChannel?
    @State private var newGroupChannel: LiveTVChannel?
    /// A locked group waiting for the parental PIN.
    @State private var pinCategory: LiveTVGuideCategory?
    /// The programme Select was held on: its menu is open.
    @State private var held: HeldProgramme?
    /// A short confirmation at the bottom ("Added to Favourites").
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?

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
        var channel: LiveTVChannel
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
    private var previewChannel: LiveTVChannel? {
        guard !isOverlay, !isCovered, scenePhase == .active, !showSearch, catchUpChannel == nil,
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
            LiveTVSelectHoldCatcher(isActive: holdOpensMenu, onHold: openHeldMenu)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: notice)
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : LiveTVTokens.ease(LiveTVTokens.sidebarDuration), value: model.mode)
        .onChange(of: focus) { _, new in model.focusMoved(to: new) }
        .onChange(of: previewKey) { _, _ in preview.show(previewChannel) }
        .onAppear { preview.show(previewChannel) }
        .onDisappear { preview.stop(releasingEngine: true) }
        .onChange(of: model.focusRequest) { _, request in
            // Never pull focus out of the top bar.
            guard let request, !isTopMenuFocused else { return }
            focus = request.target
        }
        .fullScreenCover(item: $pinCategory) { category in
            LiveTVPINView(mode: .verify) { unlocked in
                pinCategory = nil
                if unlocked { Task { await model.unlock(category) } }
            }
        }
        .fullScreenCover(isPresented: $showSearch, onDismiss: playPending) {
            LiveTVSearchView(source: model.source, onPlay: { channel, programme, fromStart in
                pendingWatch = (channel, programme, fromStart)
                showSearch = false
            }, onClose: { showSearch = false })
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
        .onExitCommand {
            if isGrid {
                model.mode = .sidebar
                if let id = model.selectedCategoryID { focus = .category(id) }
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
            model.mode = .sidebar
            focus = .category(model.selectedCategoryID ?? model.categories.first?.id ?? "")
        }
    }

    // MARK: Background

    private var background: some View {
        ZStack {
            LiveTVTokens.backgroundGradient
                .opacity(isOverlay ? 0.88 : 1)
            // Radial glow 900×560 at (80%, 22%) in the focused channel's tint.
            RadialGradient(
                colors: [(model.heroChannel.map(LiveTVChannelStyle.tint(for:)) ?? .clear).opacity(0.33), .clear],
                center: UnitPoint(x: 0.8, y: 0.22), startRadius: 0, endRadius: 560 * 0.7
            )
            .scaleEffect(x: 900.0 / 560.0, y: 1, anchor: UnitPoint(x: 0.8, y: 0.22))
            .animation(LiveTVTokens.ease(LiveTVTokens.glowDuration), value: model.heroChannel?.streamID)
        }
        .frame(width: 1920, height: 1080)
        .allowsHitTesting(false)
    }

    // MARK: Hero

    private var heroView: LiveTVGuideHero {
        LiveTVGuideHero(model: model, focus: $focus, livePreview: isOverlay ? nil : preview) { channel, programme, fromStart in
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
                Button(LiveTVText.settings) { onOpenSettings() }
            }
        }
    }

    /// What can be done with a channel (and the programme picked on it): the
    /// ⋯ menu, and the menu that pressing and holding Select on a channel
    /// or programme opens.
    @ViewBuilder
    private func channelActions(_ channel: LiveTVChannel, _ programme: LiveTVProgramme?) -> some View {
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
            }
        }
        if channel.hasArchive, LiveTVSettings.shared.catchUpEnabled, !isOverlay {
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

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button {
                model.mode = .sidebar
                if let id = model.selectedCategoryID { focus = .category(id) }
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

            if let activity = monitor.activity(model.source.accountID) {
                syncStatus(activity)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if let notice = model.accountNotice {
                noticePill(notice)
                    .transition(.opacity)
            }

            if showsAccountSwitcher {
                accountSwitcher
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
                LiveTVPillLabel(systemImage: "clock", title: LiveTVText.jumpToNow)
            }
            .buttonStyle(LiveTVFocusStyle())
            .focused($focus, equals: .toolbar("now"))

            dayPager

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
        .animation(reduceMotion ? nil : LiveTVTokens.crossfade, value: monitor.activity(model.source.accountID))
        // Up from the toolbar always reaches the hero's buttons (Watch, ★, ⋯),
        // even where the focus engine finds nothing straight above.
        .onMoveCommand { direction in
            if direction == .up { focus = .hero("primary") }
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

            dayLabel.padding(.horizontal, 8)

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

    /// The day under the visible part of the track: scrolling back on Today
    /// reads Yesterday, then the weekday.
    private var dayLabel: some View {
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
        let dayText = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            .locale(AppLanguage.formattingLocale))
        return (Text(name).fontWeight(.semibold)
            + Text(verbatim: " · \(dayText)").fontWeight(.regular).foregroundColor(LiveTVTokens.Color.white(0.6)))
            .font(.liveTV(21))
            .foregroundStyle(.white)
            .lineLimit(1)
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
                            title: model.genreFilter.map(LiveTVGenreStyle.name) ?? LiveTVText.string("livetv.filter.all", "All"))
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
        .confirmationDialog(LiveTVText.string("livetv.guide.switchAccount", "Switch account"),
                            isPresented: $showAccounts, titleVisibility: .visible) {
            ForEach(accounts) { account in
                Button(account.id == model.source.accountID ? "✓ " + account.name : account.name) {
                    onSwitchAccount?(account.id)
                }
            }
        }
    }

    /// "Updating channels…" / "Loading TV guide · 40%" while a sync runs.
    private func syncStatus(_ activity: LiveTVSyncActivity) -> some View {
        HStack(spacing: 10) {
            ProgressView().tint(.white).scaleEffect(0.7)
            Text(activity.text)
                .font(.liveTV(19, .medium))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(LiveTVTokens.Color.white(0.8))
        .padding(.horizontal, 18)
        .frame(height: G.toolbarHeight)
        .background(Capsule().fill(LiveTVTokens.Color.white(0.07)))
        .layoutPriority(-1)
        .accessibilityElement(children: .combine)
    }

    // MARK: Empty state

    /// Shown where the rows go when the selected group has none.
    @ViewBuilder
    private var emptyState: some View {
        if model.channels.isEmpty, !model.isLoading {
            let syncing = monitor.activity(model.source.accountID) != nil
            VStack(spacing: 14) {
                if syncing { ProgressView().tint(.white) }
                Text(emptyMessage(syncing: syncing))
                    .font(.liveTV(24, .medium))
                    .foregroundStyle(LiveTVTokens.Color.white(0.7))
                    .multilineTextAlignment(.center)
            }
            .frame(width: 1920 - G.sidebarGridLeft - G.pageMargin, height: 1080 - G.gridTop - 160)
            .padding(.leading, G.sidebarGridLeft)
            .padding(.top, G.gridTop)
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
#endif
