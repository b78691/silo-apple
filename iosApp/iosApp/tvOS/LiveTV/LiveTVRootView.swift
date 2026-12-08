#if os(tvOS)
import SwiftUI

/// The Live TV tab's page. Shows the guide for the first account, or the
/// Add Xtream Account form when there is none yet.
struct LiveTVRootView: View {
    var focusRequest: Int = 0
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?

    @State private var accounts = LiveTVAccountStore.shared.accounts
    @State private var model: LiveTVGuideModel?

    var body: some View {
        Group {
            if let model {
                LiveTVGuideView(
                    model: model,
                    focusRequest: focusRequest,
                    isTopMenuFocused: isTopMenuFocused,
                    onTopMenuFocusRequest: onTopMenuFocusRequest
                )
            } else if accounts.isEmpty {
                LiveTVAddAccountView(
                    focusRequest: focusRequest,
                    isTopMenuFocused: isTopMenuFocused,
                    onTopMenuFocusRequest: onTopMenuFocusRequest
                ) { _ in
                    accounts = LiveTVAccountStore.shared.accounts
                    Task { await open() }
                }
            } else {
                LiveTVTokens.backgroundGradient
                    .ignoresSafeArea()
                    .tvPageFocusOwner(focusRequest: focusRequest, isTopMenuFocused: isTopMenuFocused,
                                      accessibilityLabel: LiveTVText.loading, onMoveUp: onTopMenuFocusRequest)
            }
        }
        .task { await open() }
    }

    private func open() async {
        guard model == nil, let account = accounts.first else { return }
        let guide = LiveTVGuideModel(source: LiveTVStoreGuideSource(accountID: account.id))
        await guide.load()
        model = guide
        // Refresh in the background only when the cache is stale (0 requests
        // otherwise), then re-read the lineup.
        let outcome = await LiveTVSyncService.shared.syncIfNeeded(accountID: account.id)
        if case .synced = outcome {
            await guide.load(preferredCategoryID: guide.selectedCategoryID)
        }
    }
}
#endif
