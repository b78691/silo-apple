#if os(tvOS)
import SwiftUI

/// The Live TV tab's page: the guide for the first account, Live TV
/// Settings, or the Add Xtream Account form when there is no account yet.
///
/// Syncs run in the background (`LiveTVSyncService`); the guide re-reads the
/// cache when `LiveTVSyncMonitor` says the lineup or the guide changed, so a
/// sync never blocks the screen and never resets where the user is.
struct LiveTVRootView: View {
    var focusRequest: Int = 0
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?

    enum Screen: Equatable { case guide, settings, addAccount, editAccount(LiveTVAccount) }

    @State private var accounts = LiveTVAccountStore.shared.accounts
    @State private var model: LiveTVGuideModel?
    @State private var isOpening = false
    @State private var playback: LiveTVPlaybackRequest?
    @State private var screen: Screen = .guide
    @State private var settingsModel = LiveTVSettingsModel()
    /// Bumped to hand focus back into the guide after leaving Settings.
    @State private var guideFocus = 0
    private let monitor = LiveTVSyncMonitor.shared

    var body: some View {
        Group {
            switch screen {
            case .settings:
                LiveTVSettingsView(
                    model: settingsModel,
                    onBack: { returnToGuide() },
                    onAddAccount: { screen = .addAccount },
                    onEditAccount: { screen = .editAccount($0) },
                    onAccountRemoved: { accountRemoved() }
                )
            case .addAccount, .editAccount:
                LiveTVAddAccountView(
                    editing: { if case .editAccount(let a) = screen { return a } else { return nil } }(),
                    focusRequest: focusRequest,
                    isTopMenuFocused: isTopMenuFocused,
                    onTopMenuFocusRequest: { screen = accounts.isEmpty ? .guide : .settings },
                    onAdded: { _ in accountsChanged() }
                )
            case .guide:
                guide
            }
        }
        .task { await open() }
        .onChange(of: monitor.lineupRevision(model?.source.accountID)) { _, _ in reloadGuide() }
        .onChange(of: monitor.guideRevision(model?.source.accountID)) { _, _ in reloadGuide() }
    }

    @ViewBuilder
    private var guide: some View {
        if let model {
            LiveTVGuideView(
                model: model,
                focusRequest: focusRequest + guideFocus,
                isTopMenuFocused: isTopMenuFocused,
                onTopMenuFocusRequest: onTopMenuFocusRequest,
                onOpenSettings: { screen = .settings },
                onWatch: { channel, programme, fromStart in
                    playback = LiveTVPlaybackRequest.make(channel: channel, programme: programme,
                                                          fromStart: fromStart, lineup: model.channels)
                }
            )
            .fullScreenCover(item: $playback) { request in
                LivePlayerScreen(request: request, guideModel: model) { playback = nil }
            }
        } else if accounts.isEmpty {
            LiveTVAddAccountView(
                focusRequest: focusRequest,
                isTopMenuFocused: isTopMenuFocused,
                onTopMenuFocusRequest: onTopMenuFocusRequest,
                onAdded: { _ in accountsChanged() }
            )
        } else {
            LiveTVTokens.backgroundGradient
                .ignoresSafeArea()
                .overlay { ProgressView().tint(.white) }
                .tvPageFocusOwner(focusRequest: focusRequest, isTopMenuFocused: isTopMenuFocused,
                                  accessibilityLabel: LiveTVText.loading, onMoveUp: onTopMenuFocusRequest)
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

    /// An account was added or edited: show its guide.
    private func accountsChanged() {
        accounts = LiveTVAccountStore.shared.accounts
        model = nil
        screen = .guide
        settingsModel.loadAccounts()
        Task { await open() }
    }

    /// Settings removed an account. Stay in Settings unless none is left.
    private func accountRemoved() {
        accounts = LiveTVAccountStore.shared.accounts
        if model?.source.accountID != accounts.first?.id { model = nil }
        if accounts.isEmpty {
            screen = .guide
        } else {
            Task { await open() }
        }
    }

    /// Loads the first account's guide from the cache. One load at a time;
    /// if the account list changed meanwhile, the new first account loads.
    private func open() async {
        guard !isOpening else { return }
        isOpening = true
        defer { isOpening = false }
        while model == nil, let account = accounts.first {
            let guide = LiveTVGuideModel(source: LiveTVStoreGuideSource(accountID: account.id))
            await guide.load()
            if Task.isCancelled || model != nil { return }
            if accounts.first?.id == account.id {
                model = guide
                startSync(accountID: account.id)
                await openLastChannel(accountID: account.id, guide: guide)
            }
        }
    }

    /// "Open last watched channel": once per app launch, the first time the
    /// guide opens.
    private func openLastChannel(accountID: String, guide: LiveTVGuideModel) async {
        guard !LiveTVSession.openedLastChannel, LiveTVSettings.shared.openLastChannel else { return }
        LiveTVSession.openedLastChannel = true
        guard let streamID = LiveTVSettings.shared.lastChannel(accountID: accountID),
              let channel = (try? await LiveTVStore.shared.channels(accountID: accountID, streamIDs: [streamID]))?.first,
              playback == nil, screen == .guide
        else { return }
        let lineup = guide.channels.contains { $0.streamID == streamID } ? guide.channels : [channel]
        playback = LiveTVPlaybackRequest.make(channel: channel, programme: nil, fromStart: false, lineup: lineup)
    }

    /// Refreshes whatever is stale in the background (no request at all when
    /// the cache is fresh). The guide updates through the sync monitor.
    private func startSync(accountID: String) {
        Task(priority: .utility) {
            let cached = (try? await LiveTVStore.shared.channelCount(accountID: accountID)) ?? 0
            guard LiveTVSettings.shared.syncOnLaunch || cached == 0 else { return }
            await LiveTVSyncService.shared.syncIfNeeded(accountID: accountID)
        }
    }
}

/// Live TV state that lasts for the app's run, not the tab's.
@MainActor
enum LiveTVSession {
    static var openedLastChannel = false
}
#endif
