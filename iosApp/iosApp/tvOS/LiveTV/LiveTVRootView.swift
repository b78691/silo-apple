#if os(tvOS)
import SwiftUI

/// The Live TV tab's page: the active account's guide, Live TV Settings, or
/// the Add Xtream Account form when there is no account yet.
///
/// Syncs run in the background (`LiveTVSyncService`, one account at a
/// time); the guide re-reads the cache when `LiveTVSyncMonitor` says the
/// lineup or the guide changed, so a sync never blocks the screen and never
/// resets where the user is.
///
/// With several accounts the guide shows one at a time (the switcher in its
/// toolbar). The active account's guide and the one before it stay loaded,
/// so switching back and forth between two providers is instant.
struct LiveTVRootView: View {
    var focusRequest: Int = 0
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?

    enum Screen: Equatable { case guide, sports, settings, addAccount, editAccount(LiveTVAccount) }

    @State private var accounts = LiveTVAccountStore.shared.accounts
    @State private var activeID = LiveTVAccountStore.shared.activeAccount?.id
    /// Loaded guides by account: the active one and the one before it.
    @State private var models: [String: LiveTVGuideModel] = [:]
    @State private var recentModelIDs: [String] = []
    @State private var isOpening = false
    @State private var playback: LiveTVPlaybackRequest?
    /// The channel the guide's player closed on, for the guide's selector.
    @State private var closedOn: IPTVChannel?
    @State private var screen: Screen = .guide
    @State private var settingsModel = LiveTVSettingsModel()
    /// Bumped to hand focus back into the guide after leaving Settings.
    @State private var guideFocus = 0
    private let monitor = LiveTVSyncMonitor.shared
    private let reminders = LiveTVReminders.shared

    private var model: LiveTVGuideModel? { activeID.flatMap { models[$0] } }

    var body: some View {
        Group {
            switch screen {
            case .settings:
                LiveTVSettingsView(
                    model: settingsModel,
                    onBack: { returnToGuide() },
                    onAddAccount: { screen = .addAccount },
                    onEditAccount: { screen = .editAccount($0) },
                    onAccountRemoved: { accountRemoved() },
                    onShowAccount: { id in
                        switchAccount(to: id)
                        returnToGuide()
                    },
                    onRestored: { restored() }
                )
            case .addAccount, .editAccount:
                LiveTVAddAccountView(
                    editing: { if case .editAccount(let a) = screen { return a } else { return nil } }(),
                    focusRequest: focusRequest,
                    isTopMenuFocused: isTopMenuFocused,
                    onTopMenuFocusRequest: { screen = accounts.isEmpty ? .guide : .settings },
                    onAdded: { accountAdded($0) },
                    onRestored: { restored() }
                )
            case .guide:
                guide
            case .sports:
                sports
            }
        }
        .task {
            settingsModel.activeAccountID = activeID
            reminders.startClock()
            await open()
        }
        // For the network log: requests while the tab is on screen are yours.
        .onAppear {
            LiveTVActivity.shared.enter(.tab)
            LiveTVNetworkLog.shared.prune()
            LiveTVPlaybackLog.shared.prune()
            // Crashes are written down only while Live TV is on screen
            // (the player and Multiview are covers over this view).
            LiveTVCrashRecorder.arm()
            // Channel lists due for their automatic update are fetched now,
            // and the next one is set (only while the tab is on screen).
            LiveTVAutoUpdate.shared.tabAppeared()
        }
        .onDisappear {
            LiveTVActivity.shared.leave(.tab)
            LiveTVCrashRecorder.disarm()
            LiveTVAutoUpdate.shared.tabDisappeared()
            // Reminders are the Live TV tab's: none over the rest of Silo.
            // (The player covers the tab without leaving it.)
            if playback == nil { reminders.stopClock() }
        }
        .onChange(of: activeID) { _, id in settingsModel.activeAccountID = id }
        .onChange(of: monitor.lineupRevision(activeID)) { _, _ in reloadGuide() }
        .onChange(of: monitor.guideRevision(activeID)) { _, _ in
            reloadGuide()
            // Programmes may have moved, and series have new showings.
            Task { await reminders.refresh() }
        }
        // Back from the player: Recent has a new first channel.
        .onChange(of: playback == nil) { _, closed in if closed { reloadGuide() } }
        // A reminded programme starting (the player shows its own while it plays).
        .alert(LiveTVText.string("livetv.reminder.title", "Starting now"), isPresented: reminderShown,
               presenting: reminders.due) { reminder in
            Button(LiveTVText.string("livetv.reminder.watch", "Watch")) { watch(reminder) }
            Button(LiveTVText.string("livetv.reminder.dismiss", "Dismiss"), role: .cancel) {}
        } message: { reminder in
            Text(verbatim: "\(reminder.title) · \(reminder.channelName)")
        }
    }

    @ViewBuilder
    private var guide: some View {
        if let model {
            IPTVGuideView(
                model: model,
                focusRequest: focusRequest + guideFocus,
                isTopMenuFocused: isTopMenuFocused,
                onTopMenuFocusRequest: onTopMenuFocusRequest,
                onOpenSettings: { screen = .settings },
                onOpenSports: { screen = .sports },
                accounts: accounts,
                onSwitchAccount: { switchAccount(to: $0) },
                onAccountsChanged: {
                    accounts = LiveTVAccountStore.shared.accounts
                    settingsModel.loadAccounts()
                },
                onWatch: { channel, programme, fromStart in
                    let request = LiveTVPlaybackRequest.make(channel: channel, programme: programme,
                                                             fromStart: fromStart, lineup: model.channels)
                    if case .live = request.mode { LiveTVGuidePreview.handOver(channel) }
                    playback = request
                },
                isCovered: playback != nil,
                onMultiview: { channel in
                    playback = LiveTVPlaybackRequest(channel: channel, lineup: [], mode: .live, startsInMultiview: true)
                }
            )
            // One guide per account: a switch gives the guide a fresh view
            // (focus state and all) for the other account's model.
            .id(model.source.accountID)
            // Back from the player: the guide's selector goes to the channel
            // that was on screen, once the player has gone (focus can't move
            // while it is still covering the guide).
            .fullScreenCover(item: $playback, onDismiss: {
                guard let channel = closedOn else { return }
                closedOn = nil
                Task { await model.returnFocus(to: channel) }
            }) { request in
                LivePlayerScreen(request: request, guideModel: model) { channel in
                    closedOn = channel
                    playback = nil
                }
            }
        } else if accounts.isEmpty {
            LiveTVAddAccountView(
                focusRequest: focusRequest,
                isTopMenuFocused: isTopMenuFocused,
                onTopMenuFocusRequest: onTopMenuFocusRequest,
                onAdded: { accountAdded($0) },
                onRestored: { restored() }
            )
        } else {
            LiveTVTokens.backgroundGradient
                .ignoresSafeArea()
                .overlay { ProgressView().tint(.white) }
                .tvPageFocusOwner(focusRequest: focusRequest, isTopMenuFocused: isTopMenuFocused,
                                  accessibilityLabel: LiveTVText.loading, onMoveUp: onTopMenuFocusRequest)
        }
    }

    /// The Sports hub. Its games play in the same player as the guide's,
    /// with the guide's overlay; Back returns to the guide.
    @ViewBuilder
    private var sports: some View {
        if let model {
            SportsHubView(
                onClose: { returnToGuide() },
                onWatch: { channel, lineup in
                    playback = LiveTVPlaybackRequest(channel: channel, lineup: lineup, mode: .live)
                },
                onMultiview: { channels in
                    guard let first = channels.first else { return }
                    playback = LiveTVPlaybackRequest(channel: first, lineup: [], mode: .live, startsInMultiview: true,
                                                     multiviewExtras: Array(channels.dropFirst()))
                }
            )
            .fullScreenCover(item: $playback) { request in
                LivePlayerScreen(request: request, guideModel: model) { _ in playback = nil }
            }
        } else {
            guide
        }
    }

    private var reminderShown: Binding<Bool> {
        Binding(
            get: { reminders.due != nil && playback == nil && (screen == .guide || screen == .sports) },
            set: { if !$0 { reminders.dismissDue() } }
        )
    }

    /// "Watch" on a reminder: its account (switching if needed), its channel, live.
    private func watch(_ reminder: LiveTVReminder) {
        reminders.dismissDue()
        if reminder.accountID != activeID { switchAccount(to: reminder.accountID) }
        Task {
            guard let channel = (try? await IPTVStore.shared.channels(
                accountID: reminder.accountID, streamIDs: [reminder.streamID]))?.first else { return }
            let current = model?.channels ?? []
            let lineup = current.contains { $0.streamID == channel.streamID } ? current : [channel]
            playback = LiveTVPlaybackRequest.make(channel: channel, programme: nil, fromStart: false, lineup: lineup)
        }
    }

    private func returnToGuide() {
        screen = .guide
        guideFocus += 1
        // Settings may have hidden, locked or reordered groups.
        reloadGuide()
    }

    private func reloadGuide() {
        guard let model else { return }
        Task { await model.reload() }
    }

    // MARK: Accounts

    /// The guide's account switcher, or Settings' "Show in Guide".
    private func switchAccount(to id: String) {
        guard id != activeID, accounts.contains(where: { $0.id == id }) else { return }
        LiveTVAccountStore.shared.setActiveAccount(id)
        activeID = id
        guideFocus += 1
        if let cached = models[id] {
            // Instant: the cached guide shows at once, then catches up with
            // any sync that finished while it was in the background.
            noteUsed(id)
            Task { await cached.reload() }
            startSync(accountID: id)
        } else {
            Task { await open() }
        }
    }

    /// An account was added (it becomes the one shown) or edited (its cached
    /// guide may belong to the old login).
    private func accountAdded(_ account: LiveTVAccount) {
        accounts = LiveTVAccountStore.shared.accounts
        models[account.id] = nil
        LiveTVAccountStore.shared.setActiveAccount(account.id)
        activeID = account.id
        screen = .guide
        guideFocus += 1
        settingsModel.loadAccounts()
        Task { await open() }
    }

    /// A phone backup replaced everything: start over from the restored
    /// accounts, on the guide.
    private func restored() {
        accounts = LiveTVAccountStore.shared.accounts
        models = [:]
        recentModelIDs = []
        activeID = LiveTVAccountStore.shared.activeAccount?.id
        settingsModel = LiveTVSettingsModel()
        settingsModel.activeAccountID = activeID
        screen = .guide
        guideFocus += 1
        Task { await open() }
    }

    /// Settings removed an account. Stay in Settings unless none is left.
    private func accountRemoved() {
        accounts = LiveTVAccountStore.shared.accounts
        let ids = Set(accounts.map(\.id))
        models = models.filter { ids.contains($0.key) }
        recentModelIDs.removeAll { !ids.contains($0) }
        if let activeID, ids.contains(activeID) { return }
        activeID = LiveTVAccountStore.shared.activeAccount?.id
        if accounts.isEmpty {
            screen = .guide
        } else {
            Task { await open() }
        }
    }

    /// Keeps the guides of the two most recently shown accounts loaded and
    /// lets the others go (each holds its rows' listings in memory).
    private func noteUsed(_ id: String) {
        recentModelIDs.removeAll { $0 == id }
        recentModelIDs.insert(id, at: 0)
        for stale in recentModelIDs.dropFirst(2) { models[stale] = nil }
        recentModelIDs = Array(recentModelIDs.prefix(2))
    }

    /// Loads the active account's guide from the cache. One load at a time;
    /// if the active account changed meanwhile, that one loads next. The
    /// first load of the app's run follows "When Live TV opens".
    private func open() async {
        guard !isOpening else { return }
        isOpening = true
        defer { isOpening = false }
        while let id = activeID, models[id] == nil, accounts.contains(where: { $0.id == id }) {
            let startup: IPTVSettings.Startup? = LiveTVSession.startupApplied ? nil : IPTVSettings.shared.startup
            LiveTVSession.startupApplied = true
            let guide = LiveTVGuideModel(source: LiveTVStoreGuideSource(accountID: id))
            await guide.load(preferredCategoryID: startup == .favourites ? "★favourites" : nil)
            if Task.isCancelled { return }
            guard activeID == id, models[id] == nil else { continue }
            models[id] = guide
            noteUsed(id)
            LiveTVAccountFacts.warmUp(id)
            startSync(accountID: id)
            if startup == .lastChannel { await openLastChannel(accountID: id, guide: guide) }
        }
    }

    /// "When Live TV opens: Last channel": plays it, once per app launch.
    private func openLastChannel(accountID: String, guide: LiveTVGuideModel) async {
        guard let streamID = IPTVSettings.shared.lastChannel(accountID: accountID),
              let channel = (try? await IPTVStore.shared.channels(accountID: accountID, streamIDs: [streamID]))?.first,
              playback == nil, screen == .guide
        else { return }
        let lineup = guide.channels.contains { $0.streamID == streamID } ? guide.channels : [channel]
        playback = LiveTVPlaybackRequest.make(channel: channel, programme: nil, fromStart: false, lineup: lineup)
    }

    /// Refreshes whatever is stale in the background (no request at all when
    /// the cache is fresh). The guide updates through the sync monitor.
    private func startSync(accountID: String) {
        Task(priority: .utility) {
            let cached = (try? await IPTVStore.shared.channelCount(accountID: accountID)) ?? 0
            guard IPTVSettings.shared.syncOnLaunch || cached == 0 else { return }
            await LiveTVSyncService.shared.syncIfNeeded(accountID: accountID)
        }
    }
}

/// Live TV state that lasts for the app's run, not the tab's.
@MainActor
enum LiveTVSession {
    /// "When Live TV opens" has been applied this run.
    static var startupApplied = false
}
#endif
