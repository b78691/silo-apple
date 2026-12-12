#if os(tvOS)
import SwiftUI

/// The guide's Switch Account, as a card like the hold menus: click an
/// account to show it; hold one for Rename, Refresh Now and Make Default
/// (the account Live TV opens on).
struct LiveTVAccountSwitcher: View {
    var currentID: String
    var onSwitch: (String) -> Void
    /// `true` when an account was renamed or made default.
    var onClose: (Bool) -> Void

    private enum Stage: Equatable { case list, actions(String), rename(String) }
    private enum Field: Hashable { case account(String), rename, refresh, makeDefault, name, save, cancel }

    @State private var stage: Stage = .list
    @State private var accounts = LiveTVAccountStore.shared.accounts
    @State private var name = ""
    @State private var changed = false
    @State private var refreshMessage: String?
    @State private var refreshing = false
    @State private var syncedAt: [String: Date] = [:]
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let store = LiveTVAccountStore.shared

    var body: some View {
        ZStack(alignment: .topTrailing) {
            LiveTVEditScrim()
            VStack(alignment: .trailing, spacing: 18) {
                listCard
                if case .actions(let id) = stage, let account = account(id) { actionsCard(account) }
                if case .rename(let id) = stage, let account = account(id) { renameCard(account) }
            }
            .padding(.top, 300)
            .padding(.trailing, LiveTVTokens.Guide.pageMargin)
            LiveTVSelectHoldCatcher(isActive: heldAccount != nil, onHold: { if let id = heldAccount { show(.actions(id)) } })
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .frame(width: 1920, height: 1080, alignment: .topTrailing)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand {
            switch stage {
            case .list: onClose(changed)
            case .actions(let id): show(.list, focusOn: id)
            case .rename(let id): show(.actions(id))
            }
        }
        .task {
            focusSoon(.account(currentID))
            for account in accounts {
                syncedAt[account.id] = (try? await LiveTVStore.shared.status(for: account.id))?.lastChannelSync
            }
        }
    }

    /// The account focused in the list, while the list is what's open.
    private var heldAccount: String? {
        guard stage == .list, case .account(let id) = focus else { return nil }
        return id
    }

    private func account(_ id: String) -> LiveTVAccount? { accounts.first { $0.id == id } }

    // MARK: Cards

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LiveTVText.string("livetv.accounts.title", "SWITCH ACCOUNT"))
                .font(.liveTV(15, .bold)).tracking(2).foregroundStyle(LiveTVTokens.Color.white(0.55))
                .padding(.bottom, 4)
            ForEach(accounts) { account in
                LiveTVEditOption(title: account.name, subtitle: subtitle(account),
                                 symbol: account.id == currentID ? "checkmark" : "tv",
                                 width: 500, focus: $focus, field: Field.account(account.id)) {
                    guard !LiveTVSelectHoldCatcher.justHeld() else { return }
                    onSwitch(account.id)
                }
                .disabled(stage != .list)
            }
            Text(LiveTVText.string("livetv.accounts.hint", "Hold an account for more"))
                .font(.liveTV(14)).foregroundStyle(LiveTVTokens.Color.white(0.4))
                .padding(.top, 4)
        }
        .frame(width: 500, alignment: .leading)
        .liveTVEditCard()
        .opacity(stage == .list ? 1 : 0.6)
    }

    private func subtitle(_ account: LiveTVAccount) -> String {
        var parts: [String] = []
        if account.id == currentID { parts.append(LiveTVText.string("livetv.accounts.showing", "Showing")) }
        if store.defaultAccountID == account.id { parts.append(LiveTVText.string("livetv.accounts.default", "default")) }
        parts.append(URL(string: account.server)?.host ?? account.server)
        return parts.joined(separator: " · ")
    }

    private func actionsCard(_ account: LiveTVAccount) -> some View {
        let isDefault = store.defaultAccountID == account.id
        let synced = syncedAt[account.id].map { LiveTVSettingsModel.backupTime($0) }
        return VStack(alignment: .leading, spacing: 8) {
            LiveTVEditHeader(title: account.name,
                             subtitle: [URL(string: account.server)?.host,
                                        synced.map { LiveTVText.string("livetv.accounts.synced", "synced \($0)") }]
                                .compactMap { $0 }.joined(separator: " · "))
            LiveTVEditOption(title: LiveTVText.string("livetv.catedit.rename", "Rename"), symbol: "pencil",
                             width: 500, focus: $focus, field: Field.rename) { show(.rename(account.id)) }
            LiveTVEditOption(title: LiveTVText.string("livetv.settings.refreshNow", "Refresh Now"),
                             subtitle: refreshMessage ?? LiveTVText.string("livetv.accounts.refreshSub", "Channels and guide"),
                             symbol: "arrow.clockwise", width: 500, focus: $focus, field: Field.refresh) {
                refresh(account.id)
            }
            .disabled(refreshing)
            LiveTVEditOption(title: isDefault ? LiveTVText.string("livetv.accounts.isDefault", "Default Account")
                                : LiveTVText.string("livetv.accounts.makeDefault", "Make Default"),
                             subtitle: isDefault ? LiveTVText.string("livetv.accounts.isDefaultSub", "Select to stop opening on it")
                                : LiveTVText.string("livetv.accounts.makeDefaultSub", "Live TV opens on this account"),
                             symbol: isDefault ? "checkmark.circle.fill" : "house",
                             width: 500, focus: $focus, field: Field.makeDefault) {
                store.defaultAccountID = isDefault ? nil : account.id
                changed = true
                show(.actions(account.id))
            }
        }
        .frame(width: 500, alignment: .leading)
        .liveTVEditCard()
        .transition(.opacity.combined(with: .offset(y: 12)))
    }

    private func renameCard(_ account: LiveTVAccount) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(LiveTVText.string("livetv.catedit.rename", "Rename")).font(.liveTV(24, .bold))
            TextField(account.name, text: $name)
                .font(.liveTV(24))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focus = .save }
                .focused($focus, equals: .name)
                .frame(width: 500)
            HStack(spacing: 12) {
                LiveTVEditButton(title: LiveTVText.string("livetv.entry.save", "Save"), kind: .primary,
                                 focus: $focus, field: Field.save) { rename(account) }
                LiveTVEditButton(title: LiveTVText.string("livetv.entry.cancel", "Cancel"),
                                 focus: $focus, field: Field.cancel) { show(.actions(account.id)) }
            }
            .focusSection()
        }
        .frame(width: 500, alignment: .leading)
        .liveTVEditCard()
    }

    // MARK: Actions

    private func show(_ next: Stage, focusOn id: String? = nil) {
        refreshMessage = nil
        withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.25)) { stage = next }
        switch next {
        case .list: focusSoon(.account(id ?? currentID))
        case .actions: focusSoon(.rename)
        case .rename(let id):
            name = account(id)?.name ?? ""
            focusSoon(.name)
        }
    }

    private func focusSoon(_ field: Field) {
        Task { @MainActor in
            await Task.yield()
            focus = field
        }
    }

    private func rename(_ account: LiveTVAccount) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != account.name {
            var renamed = account
            renamed.name = String(trimmed.prefix(40))
            try? store.update(renamed, password: nil)
            accounts = store.accounts
            changed = true
        }
        show(.actions(account.id))
    }

    private func refresh(_ accountID: String) {
        refreshing = true
        refreshMessage = LiveTVText.string("livetv.settings.refreshing", "Refreshing…")
        Task {
            let outcome = await LiveTVSyncService.shared.refreshNow(accountID: accountID)
            refreshing = false
            switch outcome {
            case .synced, .upToDate:
                refreshMessage = LiveTVText.string("livetv.settings.justNow", "Updated just now")
                syncedAt[accountID] = Date()
            case .throttled:
                refreshMessage = LiveTVText.string("livetv.settings.throttled", "Refreshed a moment ago")
            case .failed(let error):
                refreshMessage = LiveTVErrorText.message(for: error)
            case .missingAccount:
                refreshMessage = LiveTVText.string("livetv.settings.noPassword", "The saved password is missing. Edit the account.")
            case .backingOff, .cancelled:
                refreshMessage = nil
            }
        }
    }
}
#endif
