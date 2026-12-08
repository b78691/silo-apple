#if os(tvOS)
import SwiftUI

/// The Live TV tab's page: the guide for the first account, Live TV
/// Settings, or the Add Xtream Account form when there is no account yet.
struct LiveTVRootView: View {
    var focusRequest: Int = 0
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?

    enum Screen: Equatable { case guide, settings, addAccount, editAccount(LiveTVAccount) }

    @State private var accounts = LiveTVAccountStore.shared.accounts
    @State private var model: LiveTVGuideModel?
    @State private var playback: LiveTVPlaybackRequest?
    @State private var screen: Screen = .guide
    @State private var settingsModel = LiveTVSettingsModel()
    /// Bumped to hand focus back into the guide after leaving Settings.
    @State private var guideFocus = 0

    var body: some View {
        Group {
            switch screen {
            case .settings:
                LiveTVSettingsView(
                    model: settingsModel,
                    onBack: { returnToGuide() },
                    onAddAccount: { screen = .addAccount },
                    onEditAccount: { screen = .editAccount($0) }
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
                .tvPageFocusOwner(focusRequest: focusRequest, isTopMenuFocused: isTopMenuFocused,
                                  accessibilityLabel: LiveTVText.loading, onMoveUp: onTopMenuFocusRequest)
        }
    }

    private func returnToGuide() {
        screen = .guide
        guideFocus += 1
        Task { await model?.load(preferredCategoryID: model?.selectedCategoryID) }
    }

    private func accountsChanged() {
        accounts = LiveTVAccountStore.shared.accounts
        model = nil
        screen = .guide
        Task {
            await settingsModel.load()
            await open()
        }
    }

    private func open() async {
        guard model == nil, let account = accounts.first else { return }
        let guide = LiveTVGuideModel(source: LiveTVStoreGuideSource(accountID: account.id))
        await guide.load()
        model = guide
        // Refresh in the background only when the cache is stale (0 requests
        // otherwise), then re-read the lineup.
        let cachedChannels = (try? await LiveTVStore.shared.channelCount(accountID: account.id)) ?? 0
        guard LiveTVSettings.shared.syncOnLaunch || cachedChannels == 0 else { return }
        let outcome = await LiveTVSyncService.shared.syncIfNeeded(accountID: account.id)
        if case .synced = outcome {
            await guide.load(preferredCategoryID: guide.selectedCategoryID)
        }
    }
}
#endif
