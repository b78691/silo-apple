#if os(tvOS)
import SwiftUI

/// Live TV Settings (designs 06–10): sections on the left, the selected
/// section's groups on the right. Two native focus sections, as in Silo's
/// own Settings: Right from a section enters its first control, Left
/// returns to the section, Back returns to the guide.
struct LiveTVSettingsView: View {
    @Bindable var model: LiveTVSettingsModel
    var onBack: () -> Void
    var onAddAccount: () -> Void = {}
    var onEditAccount: (LiveTVAccount) -> Void = { _ in }
    var onAccountRemoved: () -> Void = {}
    /// Makes another account the one the guide shows.
    var onShowAccount: (String) -> Void = { _ in }
    /// A phone backup was restored: Live TV reloads.
    var onRestored: () -> Void = {}
    /// Demo screenshots: the control to focus in the detail pane.
    var demoFocus: String?

    enum Focus: Hashable {
        case section(LiveTVSettingsModel.Section)
        case control(String)
    }

    @FocusState private var focus: Focus?
    @State private var choice: LiveTVChoice?
    @State private var groupEditor: GroupEditor?
    @State private var pinEntry = false
    @State private var orderAccount: String?
    @State private var confirmRemove: LiveTVAccount?
    @State private var channelEditor: LiveTVChannelEditor?
    @State private var themePicker: LiveTVThemePicker.Kind?
    @State private var sportsDBKeyEntry = false
    @State private var sportsLeagues = false
    /// The result of checking the last key entered, under its row.
    @State private var sportsDBKeyStatus: String?
    @State private var apiSportsKeyEntry = false
    /// The result of the last API-Sports key check, under its row.
    @State private var apiSportsKeyStatus: String?
    /// Back up to iPhone / Restore from iPhone.
    @State private var phoneTransfer: LiveTVPhoneBackupView.Kind?
    @State private var phoneRestored = false
    @State private var networkLog = false
    @State private var playbackLog = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let monitor = LiveTVSyncMonitor.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            if LiveTVTheme.shared.background == .silo {
                RadialGradient(colors: [Color(liveTVHex: "#2a5b8c").opacity(0.28), .clear],
                               center: UnitPoint(x: 0.85, y: 0), startRadius: 0, endRadius: 420)
                    .scaleEffect(x: 1000.0 / 600.0, y: 1, anchor: UnitPoint(x: 0.85, y: 0))
            }

            title.padding(.leading, 88).padding(.top, 160)
            sections.padding(.leading, 88).padding(.top, 252)
            detail
                .frame(width: 1920 - 668 - 88, height: 1080 - 252, alignment: .top)
                // Scrolled content stops just above the pane instead of going
                // up under the title and Silo's top bar (Movies, Series…).
                // Room is left around it for a focused row's lift.
                .padding(.horizontal, 30).padding(.top, 20)
                .clipped()
                .padding(.horizontal, -30).padding(.top, -20)
                .padding(.leading, 668).padding(.top, 252)

            LinearGradient(colors: [LiveTVTokens.Color.backgroundBottom.opacity(0), LiveTVTokens.Color.backgroundBottom],
                           startPoint: .top, endPoint: .bottom)
                .frame(width: 1920, height: 90)
                .padding(.top, 990)
                .allowsHitTesting(false)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand {
            if case .control = focus { focus = .section(model.section) } else { onBack() }
        }
        .onChange(of: focus) { _, new in
            if case .section(let s) = new, s != model.section {
                withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.25)) { model.section = s }
            }
        }
        .task {
            // The accounts are known at once, so focus lands and every button
            // works straight away; the cached figures follow.
            model.loadAccounts()
            // One layout pass, so the controls exist when focus moves in.
            try? await Task.sleep(nanoseconds: 150_000_000)
            if let demoFocus { focus = .control(demoFocus) } else { focus = .section(model.section) }
            await model.load()
        }
        .confirmationDialog(choice?.title ?? "", isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
                            titleVisibility: .visible) {
            ForEach(choice?.options ?? [], id: \.label) { option in
                Button(option.label) { option.apply(); model.changed() }
            }
        } message: {
            if let message = choice?.message { Text(message) }
        }
        .confirmationDialog(LiveTVText.string("livetv.settings.removeTitle", "Remove this account?"),
                            isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }),
                            titleVisibility: .visible, presenting: confirmRemove) { account in
            // The account comes from `presenting`: the dialog clears
            // `confirmRemove` as it closes, possibly before this runs.
            Button(LiveTVText.string("livetv.settings.remove", "Remove"), role: .destructive) {
                Task {
                    await model.remove(account.id)
                    onAccountRemoved()
                    focus = .section(.accounts)
                }
            }
        }
        .fullScreenCover(item: $groupEditor) { editor in
            LiveTVGroupListView(editor: editor) { groupEditor = nil; model.changed() }
        }
        .fullScreenCover(isPresented: Binding(get: { orderAccount != nil }, set: { if !$0 { orderAccount = nil } })) {
            if let id = orderAccount {
                LiveTVCategoryOrderView(accountID: id) { orderAccount = nil; model.changed() }
            }
        }
        .fullScreenCover(item: $channelEditor, onDismiss: { model.changed() }) { editor in
            switch editor {
            case .hidden(let id):
                LiveTVHiddenChannelsView(accountID: id) { channelEditor = nil }
            case .groups(let id):
                LiveTVMyGroupsView(accountID: id) { channelEditor = nil }
            case .favouritesOrder(let id):
                LiveTVFavouritesOrderView(accountID: id) { channelEditor = nil }
            case .customGuide(let id):
                LiveTVTextEntryView(
                    title: LiveTVText.string("livetv.customGuide.title", "Guide address"),
                    prompt: "http://epg.example.com/guide.xml.gz",
                    initial: LiveTVAccountStore.shared.customGuideURL(id)?.absoluteString ?? "",
                    keyboard: .URL,
                    note: LiveTVText.string("livetv.customGuide.note",
                                            "An XMLTV file (.xml or .xml.gz) to use instead of the provider's guide. Leave it empty to go back to the provider's.")
                ) { text in
                    channelEditor = nil
                    guard let text else { return }
                    Task { await model.setCustomGuide(text, accountID: id) }
                }
            }
        }
        .fullScreenCover(item: $themePicker) { kind in
            LiveTVThemePicker(kind: kind) { themePicker = nil }
        }
        .fullScreenCover(isPresented: $sportsLeagues, onDismiss: { model.changed() }) {
            SportsLeaguePicker { sportsLeagues = false }
        }
        .fullScreenCover(isPresented: $sportsDBKeyEntry, onDismiss: { model.changed() }) {
            LiveTVTextEntryView(
                title: LiveTVText.string("livetv.settings.sportsDBKey", "TheSportsDB key"),
                prompt: LiveTVText.string("livetv.settings.sportsDBKeyPrompt", "Your API key"),
                initial: model.settings.sportsDBKey ?? "",
                keyboard: .URL,
                note: LiveTVText.string("livetv.settings.sportsDBKeyNote",
                                        "Sports data comes from ESPN. When ESPN is busy or rate-limited, Live TV switches to TheSportsDB. Its free key is shared and limited; your own key (thesportsdb.com) gives full tables and live scores. Leave it empty for the free key.")
            ) { text in
                sportsDBKeyEntry = false
                guard let text else { return }
                saveSportsDBKey(text)
            }
        }
        .fullScreenCover(isPresented: $apiSportsKeyEntry, onDismiss: { model.changed() }) {
            LiveTVTextEntryView(
                title: LiveTVText.string("livetv.settings.apiSportsKey", "API-Sports key"),
                prompt: LiveTVText.string("livetv.settings.sportsDBKeyPrompt", "Your API key"),
                initial: LiveTVKeychain.shared.apiSportsKey ?? "",
                keyboard: .URL,
                note: LiveTVText.string("livetv.settings.apiSportsKeyNote",
                                        "Live match stats come from ESPN first, with no key. Your own API-Sports key (dashboard.api-football.com) is used only for a match ESPN doesn't have. It is kept on this Apple TV, in the Keychain, and is not part of the settings backup. Leave it empty to remove it.")
            ) { text in
                apiSportsKeyEntry = false
                guard let text else { return }
                saveAPISportsKey(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        .fullScreenCover(item: $phoneTransfer, onDismiss: {
            model.changed()
            if phoneRestored { phoneRestored = false; onRestored() }
        }) { kind in
            LiveTVPhoneBackupView(kind: kind) { restored in
                phoneRestored = restored
                phoneTransfer = nil
            }
        }
        .fullScreenCover(isPresented: $networkLog) {
            LiveTVNetworkLogView { networkLog = false }
        }
        .fullScreenCover(isPresented: $playbackLog) {
            LiveTVPlaybackLogView { playbackLog = false }
        }
        .fullScreenCover(isPresented: $pinEntry) {
            LiveTVPINView { _ in pinEntry = false; model.changed() }
        }
    }

    /// Checks a new TheSportsDB key before using it: a key TheSportsDB
    /// refuses is not saved (the previous one stays); one that can't be
    /// checked right now is saved.
    private func saveSportsDBKey(_ text: String) {
        guard !text.isEmpty else {
            model.settings.sportsDBKey = nil
            sportsDBKeyStatus = LiveTVText.string("livetv.settings.sportsDBKeyCleared", "Using the free key")
            model.changed()
            return
        }
        sportsDBKeyStatus = LiveTVText.string("livetv.settings.sportsDBKeyChecking", "Checking the key…")
        model.changed()
        Task {
            let result = await SportsDBClient.check(key: text)
            switch result {
            case .valid:
                model.settings.sportsDBKey = text
                await SportsRequestGate.sportsDBPremium.resume()
                sportsDBKeyStatus = LiveTVText.string("livetv.settings.sportsDBKeyValid", "Key accepted: used when ESPN is busy")
            case .invalid:
                sportsDBKeyStatus = LiveTVText.string("livetv.settings.sportsDBKeyInvalid", "TheSportsDB didn't accept that key. Nothing changed.")
            case .unknown:
                model.settings.sportsDBKey = text
                sportsDBKeyStatus = LiveTVText.string("livetv.settings.sportsDBKeyUnchecked", "Saved. TheSportsDB couldn't be reached to check it.")
            }
            model.changed()
        }
    }

    /// Checks a new API-Sports key with its status call (which API-Sports
    /// doesn't count against the day's requests). A refused key isn't
    /// saved; one that can't be checked now is.
    private func saveAPISportsKey(_ text: String) {
        let settings = model.settings
        guard !text.isEmpty else {
            try? LiveTVKeychain.shared.setAPISportsKey(nil)
            settings.apiSportsQuota = nil
            LiveMatchStatsMemory.shared.keyChanged()
            apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsKeyRemoved", "Key removed: ESPN only")
            model.changed()
            return
        }
        apiSportsKeyStatus = LiveTVText.string("livetv.settings.sportsDBKeyChecking", "Checking the key…")
        model.changed()
        Task {
            switch await APISportsClient.status(key: text) {
            case .success(let quota):
                try? LiveTVKeychain.shared.setAPISportsKey(text)
                settings.apiSportsQuota = quota
                LiveMatchStatsMemory.shared.keyChanged()
                await SportsRequestGate.apiSports.resume()
                apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsKeyValid", "Key accepted")
            case .failure(.badKey):
                apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsKeyInvalid",
                                                       "API-Sports didn't accept that key. Nothing changed.")
            case .failure:
                try? LiveTVKeychain.shared.setAPISportsKey(text)
                settings.apiSportsQuota = nil
                LiveMatchStatsMemory.shared.keyChanged()
                apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsKeyUnchecked",
                                                       "Saved. API-Sports couldn't be reached to check it.")
            }
            model.changed()
        }
    }

    /// Asks API-Sports for the key's plan and today's usage again.
    private func refreshAPISportsPlan() {
        guard let key = LiveTVKeychain.shared.apiSportsKey else { return }
        let settings = model.settings
        apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsChecking", "Checking…")
        model.changed()
        Task {
            switch await APISportsClient.status(key: key) {
            case .success(let quota):
                settings.apiSportsQuota = quota
                apiSportsKeyStatus = nil
            case .failure(.badKey):
                apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsKeyRefused", "API-Sports no longer accepts this key.")
            case .failure:
                apiSportsKeyStatus = LiveTVText.string("livetv.settings.apiSportsUnreachable", "API-Sports couldn't be reached.")
            }
            model.changed()
        }
    }

    private func matchStatsRows(_ s: IPTVSettings) -> [Row] {
        let t = { (key: StaticString, value: String.LocalizationValue) in LiveTVText.string(key, value) }
        let key = LiveTVKeychain.shared.apiSportsKey
        var rows = [
            Row(id: "matchStatsSources", label: t("livetv.settings.matchStatsSources", "Sources"),
                sub: t("livetv.settings.matchStatsSourcesSub",
                       "Playback Menu › Live match stats. Nothing is requested until you turn it on"),
                kind: .value(key == nil ? t("livetv.settings.matchStatsEspnOnly", "ESPN only")
                             : t("livetv.settings.matchStatsBoth", "ESPN, then API-Sports")) {
                    choice = .matchStatsSources
                }),
            Row(id: "apiSportsKey", label: t("livetv.settings.apiSportsKey", "API-Sports key"),
                sub: apiSportsKeyStatus
                    ?? t("livetv.settings.apiSportsKeySub", "Your own key, for football matches ESPN doesn't have. Kept in the Keychain."),
                kind: .value(key.map(APISportsClient.masked) ?? t("livetv.settings.notSet", "Not set")) {
                    apiSportsKeyEntry = true
                }),
        ]
        guard key != nil else { return rows }
        rows.append(Row(id: "apiSportsPlan", label: t("livetv.settings.apiSportsPlan", "Plan"),
                        sub: t("livetv.settings.apiSportsPlanSub", "Select to check again (not counted by API-Sports)"),
                        kind: .value(Self.planLabel(s.apiSportsQuota)) { refreshAPISportsPlan() }))
        rows.append(Row(id: "apiSportsInterval", label: t("livetv.settings.apiSportsInterval", "Update every"),
                        sub: t("livetv.settings.apiSportsIntervalSub",
                               "API-Sports only; ESPN updates once a minute. Auto spreads today's requests over the match"),
                        kind: .value(Self.intervalLabel(s.apiSportsIntervalSeconds)) { choice = .apiSportsInterval(s) }))
        return rows
    }

    /// "Free · 29 of 100 used today".
    /// "All", or "9 of 13".
    static func leaguesLabel(_ hidden: Set<SportsLeague>) -> String {
        let total = SportsLeague.allCases.count
        let shown = total - hidden.count
        return hidden.isEmpty ? LiveTVText.string("livetv.filter.all", "All")
            : LiveTVText.string("livetv.settings.sportsLeaguesCount", "\(shown) of \(total)")
    }

    static func planLabel(_ quota: APISportsQuota?) -> String {
        guard let quota else { return LiveTVText.string("livetv.settings.apiSportsPlanUnknown", "Not checked") }
        let plan = quota.plan ?? "API-Sports"
        guard quota.isCurrent(now: Date()), let limit = quota.limit else { return plan }
        let used = quota.used ?? 0
        return LiveTVText.string("livetv.settings.apiSportsPlanUsage", "\(plan) · \(used) of \(limit) used today")
    }

    static func intervalLabel(_ seconds: Int) -> String {
        switch seconds {
        case 0: return LiveTVText.string("livetv.settings.auto", "Auto")
        case ..<60: return LiveTVText.string("livetv.settings.seconds", "\(seconds) seconds")
        default: return LiveTVText.string("livetv.settings.minutesShort", "\(seconds / 60) min")
        }
    }

    // MARK: Title and sections

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(LiveTVText.settings).font(.liveTV(46, .bold)).tracking(-1)
            Text(verbatim: "Xtream Codes").font(.liveTV(21)).foregroundStyle(LiveTVTokens.Color.white(0.6))
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(LiveTVSettingsModel.Section.allCases) { section in
                Button {
                    focus = .control(firstControl(of: section))
                } label: {
                    HStack(spacing: 18) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(liveTVHex: Self.tint(section)))
                            .frame(width: 48, height: 48)
                            .overlay(Image(systemName: Self.icon(section)).font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.label(section)).font(.liveTV(24, .semibold))
                            Text(model.subtitle(for: section)).font(.liveTV(16)).opacity(0.62).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 22)
                    .frame(width: 500, height: 84)
                }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 18, scale: 1.03, selected: model.section == section && !isSection))
                .focused($focus, equals: .section(section))
            }
            Text(LiveTVText.string("livetv.settings.footer",
                                   "Live TV only. Settings apply to every Xtream account; your Silo Server library is not affected."))
                .font(.liveTV(16))
                .lineSpacing(8)
                .foregroundStyle(LiveTVTokens.Color.white(0.55))
                .frame(width: 456, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 26)
        }
        .focusSection()
        .defaultFocus($focus, .section(model.section), priority: .userInitiated)
    }

    private var isSection: Bool {
        if case .section = focus { return true }
        return false
    }

    static func label(_ s: LiveTVSettingsModel.Section) -> String {
        switch s {
        case .accounts: return LiveTVText.string("livetv.settings.accounts", "Accounts")
        case .guide: return LiveTVText.string("livetv.settings.tvGuide", "TV Guide")
        case .channels: return LiveTVText.string("livetv.settings.channels", "Channels")
        case .playback: return LiveTVText.string("livetv.settings.playback", "Playback")
        case .parental: return LiveTVText.string("livetv.settings.parental", "Parental Controls")
        }
    }

    static func tint(_ s: LiveTVSettingsModel.Section) -> String {
        switch s {
        case .accounts: return "#2f6bff"
        case .guide: return "#7a4dff"
        case .channels: return "#2d8a6a"
        case .playback: return "#ff9f1c"
        case .parental: return "#ff3b5c"
        }
    }

    static func icon(_ s: LiveTVSettingsModel.Section) -> String {
        switch s {
        case .accounts: return "person"
        case .guide: return "rectangle.split.3x1"
        case .channels: return "list.bullet"
        case .playback: return "play"
        case .parental: return "lock"
        }
    }

    // MARK: Detail

    private var detail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if model.section == .accounts {
                    ForEach(model.summaries) { accountCard($0).padding(.bottom, 16) }
                    addAccountButton
                }
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(groups(for: model.section), id: \.title) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.title).font(.liveTV(14, .bold)).tracking(1.8)
                                .foregroundStyle(LiveTVTokens.Color.white(0.55))
                                .padding(.leading, 24)
                            VStack(spacing: 0) {
                                ForEach(group.rows, id: \.id) { settingRow($0) }
                            }
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LiveTVTokens.Color.white(0.06)))
                        }
                    }
                }
                .padding(.top, model.section == .accounts ? 30 : 0)
            }
            .padding(.bottom, 120)
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
        .focusSection()
        .defaultFocus($focus, .control(firstControl(of: model.section)), priority: .userInitiated)
        .id(model.section)
        .transition(.opacity)
    }

    /// The first control that can take focus in a section.
    private func firstControl(of section: LiveTVSettingsModel.Section) -> String {
        if section == .accounts { return model.summaries.first.map { "refresh.\($0.id)" } ?? "add" }
        return groups(for: section).flatMap(\.rows).first { $0.isFocusable }?.id ?? "add"
    }

    // MARK: Refresh Now

    private func isBusy(_ accountID: String?) -> Bool {
        guard let accountID else { return false }
        return monitor.activity(accountID) != nil || model.isRefreshing(accountID)
    }

    /// What the sync is doing, else the last outcome for a few seconds.
    private func refreshStatus(_ accountID: String?) -> String? {
        if let activity = monitor.activity(accountID) { return activity.text }
        if let accountID, model.isRefreshing(accountID) {
            return LiveTVText.string("livetv.settings.refreshing", "Refreshing…")
        }
        return model.refreshMessage(accountID)
    }

    // MARK: Account card

    private func accountCard(_ s: LiveTVSettingsModel.AccountSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                HStack(spacing: 18) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [Color(liveTVHex: "#2f6bff"), Color(liveTVHex: "#7a4dff")],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 64, height: 64)
                        .overlay(Image(systemName: "tv").font(.system(size: 28, weight: .semibold)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s.account.name).font(.liveTV(28, .bold))
                        Text(verbatim: "\(Self.hostAndPort(s.account.server)) · \(s.account.username)")
                            .font(.liveTV(18)).foregroundStyle(LiveTVTokens.Color.white(0.62))
                    }
                }
                Spacer()
                if model.summaries.count > 1, s.id == model.activeSummary?.id {
                    inGuideBadge.padding(.trailing, 10)
                }
                statusBadge(s.status)
            }
            HStack(spacing: 12) {
                fact(LiveTVText.string("livetv.settings.expires", "EXPIRES"),
                     s.status.expiresAt.map { $0.formatted(.dateTime.day().month(.abbreviated).year().locale(AppLanguage.formattingLocale)) } ?? "–")
                fact(LiveTVText.string("livetv.settings.connections", "CONNECTIONS"),
                     LiveTVText.string("livetv.settings.inUse", "\(s.status.activeConnections ?? 0) of \(s.status.maxConnections ?? 1) in use"))
                fact(LiveTVText.string("livetv.settings.channelsCaps", "CHANNELS"),
                     LiveTVText.string("livetv.settings.liveGroups", "\(s.channelCount) live · \(s.groupCount - model.hiddenCount(s.id)) groups"))
                fact(LiveTVText.string("livetv.settings.lastSync", "LAST SYNC"), Self.lastSync(s.status.lastChannelSync))
            }
            .padding(.top, 24)
            HStack(spacing: 12) {
                actionButton(refreshStatus(s.id) ?? LiveTVText.string("livetv.settings.refreshNow", "Refresh Now"),
                             icon: isBusy(s.id) ? "hourglass" : "arrow.clockwise", id: "refresh.\(s.id)") {
                    Task { await model.refreshNow(s.id) }
                }
                if model.summaries.count > 1, s.id != model.activeSummary?.id {
                    actionButton(LiveTVText.string("livetv.settings.showInGuide", "Show in Guide"),
                                 icon: "rectangle.split.3x1", id: "show.\(s.id)") {
                        onShowAccount(s.id)
                    }
                }
                actionButton(LiveTVText.string("livetv.settings.edit", "Edit Account"), id: "edit.\(s.id)") {
                    onEditAccount(s.account)
                }
                actionButton(LiveTVText.string("livetv.settings.remove", "Remove"), id: "remove.\(s.id)",
                             color: LiveTVTokens.Color.destructiveText) {
                    confirmRemove = s.account
                }
            }
            .padding(.top, 22)
            if let error = s.status.lastError, s.status.backoffUntil != nil {
                Label(LiveTVText.string("livetv.settings.lastError", "Last sync failed (\(error)). Paused until the next refresh."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.liveTV(17)).foregroundStyle(LiveTVTokens.Color.destructiveText)
                    .padding(.top, 16)
            }
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 28)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LiveTVTokens.Color.white(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.08), lineWidth: 1))
    }

    /// Marks the account the guide shows when there are several.
    private var inGuideBadge: some View {
        Text(LiveTVText.string("livetv.settings.inGuide", "IN GUIDE"))
            .font(.liveTV(16, .bold)).tracking(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Capsule().fill(Color(liveTVHex: "#2f6bff").opacity(0.45)))
    }

    private func statusBadge(_ status: LiveTVAccountStatus) -> some View {
        let text = (status.status ?? "–").uppercased()
        let active = status.status?.lowercased() == "active"
        return HStack(spacing: 8) {
            Circle().fill(active ? LiveTVTokens.Color.activeText : LiveTVTokens.Color.destructiveText).frame(width: 8, height: 8)
            Text(text).font(.liveTV(16, .bold)).tracking(1)
        }
        .foregroundStyle(active ? LiveTVTokens.Color.activeText : LiveTVTokens.Color.destructiveText)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule().fill((active ? LiveTVTokens.Color.success : LiveTVTokens.Color.live).opacity(0.18)))
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.liveTV(13, .bold)).tracking(1.6).foregroundStyle(LiveTVTokens.Color.white(0.55))
            Text(value).font(.liveTV(21, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.22)))
    }

    private func actionButton(_ title: String, icon: String? = nil, id: String, color: Color = .white,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 20, weight: .bold)) }
                Text(title).font(.liveTV(21, .semibold))
            }
            .padding(.horizontal, 26)
            .frame(height: 56)
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: color, focusedScale: 1.05))
        .focused($focus, equals: .control(id))
    }

    private var addAccountButton: some View {
        Button(action: onAddAccount) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 20, weight: .bold))
                Text(LiveTVText.string("livetv.settings.addAccount", "Add Xtream Account")).font(.liveTV(21, .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LiveTVTokens.Color.white(0.22), style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
        }
        .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: .white, focusedScale: 1.02, cornerRadius: 18))
        .focused($focus, equals: .control("add"))
    }

    static func hostAndPort(_ server: String) -> String {
        guard let url = URL(string: server), let host = url.host else { return server }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    static func lastSync(_ date: Date?) -> String {
        guard let date else { return LiveTVText.string("livetv.settings.never", "Never") }
        let time = LiveTVGuideFormat.clock(date)
        if Calendar.current.isDateInToday(date) { return LiveTVText.string("livetv.settings.todayAt", "Today, \(time)") }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.formattingLocale)) + ", " + time
    }

    // MARK: Rows

    struct Row {
        enum Kind {
            case toggle(Bool, (Bool) -> Void)
            case value(String, () -> Void)
            /// Read-only: shown as text, not a button.
            case info(String)
        }
        var id: String
        var label: String
        var sub: String?
        var kind: Kind

        var isFocusable: Bool {
            if case .info = kind { return false }
            return true
        }
    }

    struct SettingsGroup { var title: String; var rows: [Row] }

    @ViewBuilder
    private func settingRow(_ row: Row) -> some View {
        if case .info(let value) = row.kind {
            infoRow(row, value: value)
        } else {
            buttonRow(row)
        }
    }

    private func infoRow(_ row: Row, value: String) -> some View {
        HStack(spacing: 24) {
            rowLabel(row)
            Spacer(minLength: 12)
            rowValue(value).opacity(0.6).layoutPriority(1)
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 64)
        .accessibilityElement(children: .combine)
    }

    /// A row's name and its explanation; the explanation wraps rather than
    /// pushing the value off the row.
    private func rowLabel(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label).font(.liveTV(22, .medium)).lineLimit(1).minimumScaleFactor(0.85)
            if let sub = row.sub {
                Text(sub).font(.liveTV(16)).opacity(0.6).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 12)
    }

    /// A row's value, in full: it takes the width it needs (shrinking a
    /// little before it would be cut) and the label gives way.
    private func rowValue(_ value: String) -> some View {
        Text(value).font(.liveTV(21)).lineLimit(1).minimumScaleFactor(0.75).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 520, alignment: .trailing)
    }

    private func buttonRow(_ row: Row) -> some View {
        Button {
            switch row.kind {
            case .toggle(let on, let set): set(!on); model.changed()
            case .value(_, let action): action()
            case .info: break
            }
        } label: {
            HStack(spacing: 24) {
                rowLabel(row)
                Spacer(minLength: 12)
                switch row.kind {
                case .toggle(let on, _):
                    LiveTVSwitch(isOn: on)
                case .value(let value, _):
                    HStack(spacing: 10) {
                        rowValue(value)
                        Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold))
                    }
                    .opacity(0.72)
                    .layoutPriority(1)
                case .info(let value):
                    rowValue(value).opacity(0.6).layoutPriority(1)
                }
            }
            .padding(.horizontal, 24)
            .frame(minHeight: 64)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false))
        .focused($focus, equals: .control(row.id))
    }

    // MARK: Groups per section

    private func groups(for section: LiveTVSettingsModel.Section) -> [SettingsGroup] {
        _ = model.revision
        let s = model.settings
        let theme = LiveTVTheme.shared
        let t = { (k: StaticString, v: String.LocalizationValue) in LiveTVText.string(k, v) }
        switch section {
        case .accounts:
            var rows = [
                Row(id: "content", label: t("livetv.settings.content", "Content"),
                    sub: t("livetv.settings.contentSub", "Movies and Series always come from Silo Server"),
                    kind: .info(t("livetv.settings.liveOnly", "Live TV only"))),
                Row(id: "autoSync", label: t("livetv.settings.syncOnLaunch", "Sync channels on launch"),
                    kind: .toggle(s.syncOnLaunch) { s.syncOnLaunch = $0 }),
                Row(id: "autoUpdate", label: t("livetv.settings.autoUpdateChannels", "Update channel lists automatically"),
                    sub: t("livetv.settings.autoUpdateChannelsSub", "Fetches each account's channels again on a schedule while Live TV is open"),
                    kind: .toggle(s.autoUpdateChannels) {
                        s.autoUpdateChannels = $0
                        Task { @MainActor in LiveTVAutoUpdate.shared.settingsChanged() }
                    }),
            ]
            if s.autoUpdateChannels {
                rows.append(Row(id: "updateEvery", label: t("livetv.settings.updateEvery", "Update every"),
                                kind: .value(Self.hoursLabel(s.channelRefreshHours)) { choice = .updateEvery(s) }))
            }
            rows.append(Row(id: "ua", label: t("livetv.settings.userAgent", "User agent"),
                            kind: .value(s.userAgent) { choice = .userAgent(s) }))
            #if DEBUG
            let requests = model.summaries.map(\.requestsLast24h).reduce(0, +)
            rows.append(Row(id: "requests", label: t("livetv.settings.requests24h", "Requests in the last 24 h"),
                            kind: .info("\(requests)")))
            #endif
            return [
                SettingsGroup(title: t("livetv.settings.connection", "CONNECTION"), rows: rows),
                SettingsGroup(title: t("livetv.settings.backup", "BACKUP"), rows: [
                    Row(id: "backup", label: t("livetv.settings.backupRow", "Copy on this Apple TV"),
                        sub: t("livetv.settings.backupSub", "Brings your accounts, favourites and group changes back after the app is reinstalled"),
                        kind: .value(model.backupStatus) { model.backUpNow() }),
                    Row(id: "phoneBackup", label: t("livetv.settings.phoneBackup", "Back up to iPhone"),
                        sub: t("livetv.settings.phoneBackupSub", "A password-protected file for your phone. It restores on any install of Silo, even one signed with a new certificate"),
                        kind: .value("") { if !model.isDemo { phoneTransfer = .backup } }),
                    Row(id: "phoneRestore", label: t("livetv.settings.phoneRestore", "Restore from iPhone"),
                        sub: t("livetv.settings.phoneRestoreSub", "Replaces Live TV on this Apple TV with a backup from your phone"),
                        kind: .value("") { if !model.isDemo { phoneTransfer = .restore } }),
                ]),
                SettingsGroup(title: t("livetv.settings.privacy", "PRIVACY"), rows: [
                    Row(id: "networkLog", label: t("livetv.settings.networkLog", "Network activity"),
                        sub: t("livetv.settings.networkLogSub", "Every request Live TV makes, kept on this Apple TV. Flags any made while you weren't using Live TV"),
                        kind: .value("") { networkLog = true }),
                    Row(id: "playbackLog", label: t("livetv.settings.playbackLog", "Playback log"),
                        sub: t("livetv.settings.playbackLogSub", "A detailed record of playback for fixing problems, kept 24 hours on this Apple TV. Send it to your iPhone from here"),
                        kind: .value("") { playbackLog = true }),
                ]),
            ]
        case .guide:
            let shiftHours = Double(s.epgTimeOffsetMinutes) / 60
            let accountID = model.activeSummary?.id
            let last = model.activeSummary?.status.lastEPGSync.map { LiveTVGuideFormat.clock($0) } ?? "–"
            let channels = model.activeSummary?.channelCount ?? 0
            return [
                SettingsGroup(title: t("livetv.settings.source", "SOURCE"), rows: [
                    Row(id: "src", label: t("livetv.settings.guideSource", "Guide source"),
                        sub: t("livetv.settings.guideSourceSub", "The provider's guide, or an XMLTV address of your own"),
                        kind: .value(accountID.flatMap { LiveTVAccountStore.shared.customGuideURL($0) } == nil
                                     ? t("livetv.settings.providerXMLTV", "Provider (XMLTV)")
                                     : t("livetv.settings.customURL", "Custom XMLTV address")) {
                            if let accountID { channelEditor = .customGuide(accountID: accountID) }
                        }),
                    Row(id: "shift", label: t("livetv.settings.timeShift", "Time shift"),
                        sub: t("livetv.settings.timeShiftSub", "Use if listings look offset from the stream"),
                        kind: .value(String(format: "%@%g h", shiftHours >= 0 ? "+" : "", shiftHours)) { choice = .timeShift(s) }),
                ]),
                SettingsGroup(title: t("livetv.settings.updates", "UPDATES"), rows: [
                    Row(id: "every", label: t("livetv.settings.refreshGuide", "Refresh guide"),
                        kind: .value(t("livetv.settings.everyHours", "Every \(s.epgRefreshHours) hours")) { choice = .refreshEvery(s) }),
                    Row(id: "days", label: t("livetv.settings.daysToLoad", "Days to load"),
                        kind: .value(t("livetv.settings.days", "\(s.epgFutureDays) days")) { choice = .days(s) }),
                    Row(id: "fill", label: t("livetv.settings.fillMissing", "Fill in missing guide"),
                        sub: t("livetv.settings.fillMissingSub", "Asks the provider for a channel with no listings when you rest on it"),
                        kind: .toggle(s.fillMissingGuide) { s.fillMissingGuide = $0 }),
                    Row(id: "now", label: t("livetv.settings.refreshGuideNow", "Refresh Guide Now"),
                        kind: .value(refreshStatus(accountID) ?? t("livetv.settings.lastChannels", "Last \(last) · \(channels) channels")) {
                            if let accountID { Task { await model.refreshNow(accountID) } }
                        }),
                ]),
                SettingsGroup(title: t("livetv.settings.display", "DISPLAY"), rows: [
                    Row(id: "preview", label: t("livetv.settings.livePreview", "Live preview"),
                        sub: t("livetv.settings.livePreviewSub", "Plays the channel you rest on, muted, without changing your TV's mode"),
                        kind: .toggle(s.livePreview) { s.livePreview = $0 }),
                    Row(id: "theme", label: t("livetv.theme.guideColours", "Guide colours"),
                        sub: t("livetv.theme.guideColoursSub", "Designed pairings of background and selection"),
                        kind: .value(LiveTVThemePreset.label(theme.background, theme.selection)) { themePicker = .preset }),
                    Row(id: "themeBackground", label: t("livetv.theme.background", "Background"),
                        kind: .value(theme.background.name) { themePicker = .background }),
                    Row(id: "themeSelection", label: t("livetv.theme.selection", "Selection"),
                        sub: t("livetv.theme.selectionSub", "The highlight on the programme or row you're on"),
                        kind: .value(theme.selection.name) { themePicker = .selection }),
                    Row(id: "themeGenre", label: t("livetv.theme.genreColours", "Programme colours"),
                        kind: .value(theme.genreColours.name) { themePicker = .genre }),
                    Row(id: "badges", label: t("livetv.settings.catchUpBadges", "Show catch-up badges"),
                        sub: t("livetv.settings.catchUpBadgesSub", "For channels with archive"),
                        kind: .toggle(s.showCatchUpBadges) { s.showCatchUpBadges = $0 }),
                ]),
            ]
        case .channels:
            let summary = model.activeSummary
            let total = summary?.groupCount ?? 0
            let hidden = summary.map { model.hiddenCount($0.id) } ?? 0
            let favourites = summary.map { model.favouriteCount($0.id) } ?? 0
            let hiddenChannels = summary.map { LiveTVAccountStore.shared.hiddenChannels($0.id).count } ?? 0
            let myGroups = summary.map { LiveTVAccountStore.shared.customGroups($0.id).count } ?? 0
            return [
                SettingsGroup(title: t("livetv.settings.organise", "ORGANISE"), rows: [
                    Row(id: "groups", label: t("livetv.settings.visibleGroups", "Visible groups"),
                        kind: .value(t("livetv.settings.ofGroups", "\(total - hidden) of \(total)")) {
                            if let id = summary?.id { groupEditor = GroupEditor(accountID: id, kind: .visible) }
                        }),
                    Row(id: "catOrder", label: t("livetv.settings.categoryOrder", "Category order"),
                        sub: t("livetv.settings.categoryOrderSub", "Rearrange the groups in the guide"),
                        kind: .value(summary.map { LiveTVAccountStore.shared.categoryOrder($0.id).isEmpty } ?? true
                                     ? t("livetv.settings.provider", "Provider") : t("livetv.settings.customOrder", "Custom")) {
                            orderAccount = summary?.id
                        }),
                    Row(id: "myGroups", label: t("livetv.settings.myGroups", "My groups"),
                        sub: t("livetv.settings.myGroupsSub", "Your own groups, like Football or Kids"),
                        kind: .value(t("livetv.settings.groupsCount", "\(myGroups) groups")) {
                            if let id = summary?.id { channelEditor = .groups(accountID: id) }
                        }),
                    Row(id: "hiddenCh", label: t("livetv.settings.hiddenChannels", "Hidden channels"),
                        kind: .value(t("livetv.settings.channelsCount", "\(hiddenChannels) channels")) {
                            if let id = summary?.id { channelEditor = .hidden(accountID: id) }
                        }),
                    Row(id: "favOrder", label: t("livetv.settings.favouritesOrder", "Favourites order"),
                        kind: .value(t("livetv.settings.channelsCount", "\(favourites) channels")) {
                            if let id = summary?.id { channelEditor = .favouritesOrder(accountID: id) }
                        }),
                    Row(id: "order", label: t("livetv.settings.channelOrder", "Channel order"),
                        kind: .value(Self.orderLabel(s.channelOrder)) { choice = .order(s) }),
                    Row(id: "nums", label: t("livetv.settings.channelNumbers", "Channel numbers"),
                        kind: .value(s.channelNumbering == .provider ? t("livetv.settings.provider", "Provider")
                                     : t("livetv.settings.sequential", "Sequential")) { choice = .numbering(s) }),
                ]),
                SettingsGroup(title: t("livetv.settings.display", "DISPLAY"), rows: [
                    Row(id: "startup", label: t("livetv.settings.startup", "When Live TV opens"),
                        kind: .value(Self.startupLabel(s.startup)) { choice = .startup(s) }),
                    Row(id: "logos", label: t("livetv.settings.logos", "Show channel logos"),
                        kind: .toggle(s.showChannelLogos) { s.showChannelLogos = $0 }),
                    Row(id: "scrollNames", label: t("livetv.settings.scrollNames", "Scroll long channel names"),
                        sub: t("livetv.settings.scrollNamesSub", "A name too long to fit scrolls while you're on it, in the guide and in Multiview"),
                        kind: .toggle(s.scrollingChannelNames) { s.scrollingChannelNames = $0 }),
                    Row(id: "hideEmpty", label: t("livetv.settings.hideEmpty", "Hide channels with no guide data"),
                        kind: .toggle(s.hideChannelsWithoutGuide) { s.hideChannelsWithoutGuide = $0 }),
                ]),
                SettingsGroup(title: t("livetv.settings.sports", "SPORTS"), rows: [
                    Row(id: "sportsCountry", label: t("livetv.settings.sportsCountry", "Your country"),
                        sub: t("livetv.settings.sportsCountrySub", "Its channels are listed first for every match"),
                        kind: .value(s.sportsCountry?.name ?? t("livetv.settings.notSet", "Not set")) {
                            choice = .sportsCountry(s)
                        }),
                    Row(id: "sportsScores", label: t("livetv.settings.sportsHideScores", "Hide scores"),
                        sub: t("livetv.settings.sportsHideScoresSub", "Spoiler-free: no scores in Sports or in the player"),
                        kind: .toggle(s.sportsHideScores) { s.sportsHideScores = $0 }),
                    Row(id: "sportsLeagues", label: t("livetv.settings.sportsLeagues", "Leagues"),
                        sub: t("livetv.settings.sportsLeaguesSub", "Choose the sports and leagues Sports shows"),
                        kind: .value(Self.leaguesLabel(s.sportsHiddenLeagues)) { sportsLeagues = true }),
                    Row(id: "sportsDBKey", label: t("livetv.settings.sportsDBKey", "TheSportsDB key"),
                        sub: sportsDBKeyStatus
                            ?? t("livetv.settings.sportsDBKeySub", "Your own key, for when ESPN is rate-limited. Free key if empty."),
                        kind: .value(s.sportsDBKey.map(SportsDBClient.masked) ?? t("livetv.settings.sportsDBFree", "Free")) {
                            sportsDBKeyEntry = true
                        }),
                ]),
                SettingsGroup(title: t("livetv.settings.matchStats", "LIVE MATCH STATS"), rows: matchStatsRows(s)),
            ]
        case .playback:
            let feature: [Row] = [
                Row(id: "catchup", label: t("livetv.settings.catchUp", "Start Over & catch-up"),
                    sub: t("livetv.settings.catchUpSub", "On channels that support it"),
                    kind: .toggle(s.catchUpEnabled) { s.catchUpEnabled = $0 }),
                Row(id: "hud", label: t("livetv.settings.hud", "Playback stats HUD"),
                    sub: t("livetv.settings.hudSub", "Bitrate, buffer and stream info"),
                    kind: .toggle(s.showStatsHUD) { s.showStatsHUD = $0 }),
            ]
            var picture: [Row] = [
                Row(id: "fps", label: t("livetv.settings.frameRate", "Match frame rate"),
                    sub: t("livetv.settings.frameRateSub", "Auto follows Match Content in Apple TV Settings"),
                    kind: .value(Self.frameRateLabel(s.frameRateMatching)) { choice = .frameRateMatching(s) }),
                Row(id: "deint", label: t("livetv.settings.deinterlacing", "Deinterlacing"),
                    kind: .value(s.deinterlacing == .auto ? t("livetv.settings.auto", "Auto")
                                 : t("livetv.settings.software", "Software")) { choice = .deinterlacing(s) }),
                Row(id: "audio", label: t("livetv.settings.preferredAudio", "Preferred audio"),
                    kind: .value(Self.languageName(s.preferredAudioLanguage)) { choice = .audioLanguage(s) }),
            ]
            // Shown only when the build can render TrueHD Atmos or DTS:X at all.
            if AetherObjectAudioPolicy.isAvailable {
                picture.append(Row(id: "truehd", label: t("livetv.settings.trueHD", "TrueHD Atmos & DTS:X"),
                                   sub: t("livetv.settings.trueHDSub", "Heights for Dolby TrueHD and DTS:X when a channel carries them"),
                                   kind: .toggle(s.trueHDAtmos) { s.trueHDAtmos = $0 }))
            }
            return [
                SettingsGroup(title: t("livetv.settings.stream", "STREAM"), rows: [
                    Row(id: "fmt", label: t("livetv.settings.streamFormat", "Stream format"),
                        sub: t("livetv.settings.streamFormatSub", "MPEG-TS has the shortest delay behind live; a channel that only plays as HLS switches by itself"),
                        kind: .value(s.streamFormat == .hls ? "HLS (.m3u8)" : "MPEG-TS (.ts)") { choice = .format(s) }),
                    Row(id: "buffer", label: t("livetv.settings.buffer", "Buffer size"),
                        sub: t("livetv.settings.bufferSub", "Seconds of video kept ready: Zero starts closest to live, Normal ≈ 4–6 s behind, Large 18 s+ and steadier"),
                        kind: .value(Self.bufferLabel(s.bufferSize)) {
                            choice = .buffer(s)
                        }),
                    Row(id: "netBuffer", label: t("livetv.settings.networkBuffer", "Network buffer"),
                        sub: t("livetv.settings.networkBufferSub", "Keeps the picture at least this many seconds behind live, to play through short drops"),
                        kind: .value(Self.secondsLabel(s.networkBufferSeconds)) { choice = .networkBuffer(s) }),
                    Row(id: "reconnect", label: t("livetv.settings.reconnect", "Auto-reconnect"),
                        sub: t("livetv.settings.reconnectSub", "Retry if the stream drops"),
                        kind: .toggle(s.autoReconnect) { s.autoReconnect = $0 }),
                    Row(id: "autoBackup", label: t("livetv.settings.autoBackup", "Switch to a backup automatically"),
                        sub: t("livetv.settings.autoBackupSub", "When a channel doesn't play, switches to another version in the same category. Off: you choose"),
                        kind: .toggle(s.autoBackup) { s.autoBackup = $0 }),
                ]),
                SettingsGroup(title: t("livetv.settings.pictureSound", "PICTURE & SOUND"), rows: picture),
                SettingsGroup(title: t("livetv.settings.remote", "REMOTE"), rows: [
                    Row(id: "leftRight", label: t("livetv.settings.leftRight", "Left and Right"),
                        sub: t("livetv.settings.leftRightSub", "In full screen, with the controls hidden. Up and Down change channel; a click shows the controls"),
                        kind: .value(Self.leftRightLabel(s.playerLeftRight)) { choice = .leftRight(s) }),
                ]),
                SettingsGroup(title: t("livetv.settings.features", "FEATURES"), rows: feature),
            ]
        case .parental:
            let locked = model.activeSummary.map { model.lockedCount($0.id) } ?? 0
            return [
                SettingsGroup(title: t("livetv.settings.restrictions", "RESTRICTIONS"), rows: [
                    Row(id: "lockAdult", label: t("livetv.settings.lockAdult", "Lock adult groups"),
                        sub: t("livetv.settings.lockAdultSub", "Requires PIN to view"),
                        kind: .toggle(s.lockAdultGroups) { s.lockAdultGroups = $0 }),
                    Row(id: "hideLocked", label: t("livetv.settings.hideLocked", "Hide locked channels in guide"),
                        kind: .toggle(s.hideLockedGroups) { s.hideLockedGroups = $0 }),
                    Row(id: "pin", label: t("livetv.settings.changePIN", "Change PIN"),
                        kind: .value(!model.pinIsSet ? t("livetv.settings.notSet", "Not set")
                                     : t("livetv.settings.set", "Set")) { pinEntry = true }),
                ]),
                SettingsGroup(title: t("livetv.settings.lockedGroups", "LOCKED GROUPS"), rows: [
                    Row(id: "lgroups", label: t("livetv.settings.lockedGroupsRow", "Locked groups"),
                        kind: .value(t("livetv.settings.groupsCount", "\(locked) groups")) {
                            if let id = model.activeSummary?.id { groupEditor = GroupEditor(accountID: id, kind: .locked) }
                        }),
                ]),
            ]
        }
    }

    /// "Every 12 hours", "Every 2 days".
    static func hoursLabel(_ hours: Int) -> String {
        hours >= 48 && hours % 24 == 0
            ? LiveTVText.string("livetv.settings.everyDays", "Every \(hours / 24) days")
            : LiveTVText.string("livetv.settings.everyHours", "Every \(hours) hours")
    }

    static func secondsLabel(_ seconds: Int) -> String {
        seconds == 0 ? LiveTVText.string("livetv.settings.bufferOff", "0 seconds (off)")
            : LiveTVText.string("livetv.settings.seconds", "\(seconds) seconds")
    }

    static func bufferLabel(_ size: LiveTVBufferSize) -> String {
        switch size {
        case .zero: return LiveTVText.string("livetv.settings.zero", "Zero")
        case .normal: return LiveTVText.string("livetv.settings.normal", "Normal")
        case .large: return LiveTVText.string("livetv.settings.large", "Large")
        }
    }

    static func startupLabel(_ value: IPTVSettings.Startup) -> String {
        switch value {
        case .guide: return LiveTVText.string("livetv.startup.guide", "Guide")
        case .favourites: return LiveTVText.string("livetv.startup.favourites", "Favourites")
        case .lastChannel: return LiveTVText.string("livetv.startup.lastChannel", "Last channel")
        }
    }

    static func leftRightLabel(_ value: IPTVSettings.PlayerLeftRight) -> String {
        switch value {
        case .previousAndGuide: return LiveTVText.string("livetv.settings.leftRightPreviousGuide", "Previous channel · Mini guide")
        case .guideAndPrevious: return LiveTVText.string("livetv.settings.leftRightGuidePrevious", "Mini guide · Previous channel")
        case .skip: return LiveTVText.string("livetv.settings.leftRightSkip", "Skip back · Skip forward")
        case .showControls: return LiveTVText.string("livetv.settings.leftRightControls", "Show controls")
        }
    }

    static func frameRateLabel(_ value: IPTVSettings.FrameRateMatching) -> String {
        switch value {
        case .auto: return LiveTVText.string("livetv.settings.auto", "Auto")
        case .off: return LiveTVText.string("livetv.settings.frameRateOff", "Off")
        }
    }

    static func orderLabel(_ o: IPTVSettings.ChannelOrder) -> String {
        switch o {
        case .provider: return LiveTVText.string("livetv.settings.provider", "Provider")
        case .name: return LiveTVText.string("livetv.settings.byName", "Name")
        case .number: return LiveTVText.string("livetv.settings.byNumber", "Number")
        }
    }

    static func languageName(_ code: String?) -> String {
        guard let code else { return LiveTVText.string("livetv.settings.streamDefault", "Stream default") }
        return AppLanguage.formattingLocale.localizedString(forLanguageCode: code) ?? code
    }
}

// MARK: - Choices

/// A picker for a value row, shown as a confirmation dialog.
struct LiveTVChoice {
    struct Option { var label: String; var apply: () -> Void }
    var title: String
    var options: [Option]
    /// What the choice means in practice, shown above the options.
    var message: String? = nil

    static func userAgent(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.userAgent", "User agent"), options: [
            "Silo/1.0", "VLC/3.0.20 LibVLC/3.0.20", "IPTVSmartersPlayer", "Mozilla/5.0",
        ].map { ua in Option(label: ua) { s.userAgent = ua } })
    }

    static func sportsCountry(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.sportsCountry", "Your country"),
                     options: SportsCountry.allCases.map { c in Option(label: c.name) { s.sportsCountry = c } },
                     message: LiveTVText.string("livetv.settings.sportsCountrySub", "Its channels are listed first for every match"))
    }

    static func timeShift(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.timeShift", "Time shift"), options: (-3...3).map { h in
            Option(label: h == 0 ? "+0 h" : String(format: "%+d h", h)) { s.epgTimeOffsetMinutes = h * 60 }
        })
    }

    static func updateEvery(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.updateEvery", "Update every"),
                     options: IPTVSettings.channelRefreshChoices.map { h in
            Option(label: LiveTVSettingsView.hoursLabel(h)) {
                s.channelRefreshHours = h
                Task { @MainActor in LiveTVAutoUpdate.shared.settingsChanged() }
            }
        }, message: LiveTVText.string("livetv.settings.updateEveryNote", "How often each account's channel list is fetched again. Refresh Now still works at any time"))
    }

    static func refreshEvery(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.refreshGuide", "Refresh guide"), options: IPTVSettings.epgRefreshChoices.map { h in
            Option(label: LiveTVText.string("livetv.settings.everyHours", "Every \(h) hours")) { s.epgRefreshHours = h }
        })
    }

    static func days(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.daysToLoad", "Days to load"), options: [1, 2, 3, 5, 7].map { d in
            Option(label: LiveTVText.string("livetv.settings.days", "\(d) days")) { s.epgFutureDays = d }
        })
    }

    static func order(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.channelOrder", "Channel order"),
               options: IPTVSettings.ChannelOrder.allCases.map { o in
                   Option(label: LiveTVSettingsView.orderLabel(o)) { s.channelOrder = o }
               })
    }

    static func numbering(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.channelNumbers", "Channel numbers"), options: [
            Option(label: LiveTVText.string("livetv.settings.provider", "Provider")) { s.channelNumbering = .provider },
            Option(label: LiveTVText.string("livetv.settings.sequential", "Sequential")) { s.channelNumbering = .sequential },
        ])
    }

    static func format(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.streamFormat", "Stream format"), options: [
            Option(label: "HLS (.m3u8)") { s.streamFormat = .hls },
            Option(label: "MPEG-TS (.ts)") { s.streamFormat = .mpegTS },
        ])
    }

    /// What Live match stats ask for, and when.
    static var matchStatsSources: LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.matchStatsSources", "Sources"), options: [
            Option(label: LiveTVText.string("livetv.settings.ok", "OK")) {},
        ], message: LiveTVText.string("livetv.settings.matchStatsInfo", """
        Live match stats are off until you turn them on in the Playback Menu, and then update only while they're \
        on screen. They stop at full time, when you change to something that isn't a match, and when the player closes.

        ESPN first: no key needed, once a minute, for the leagues in Sports.

        API-Sports: only for a football match ESPN doesn't have, with your own key. One request finds the match, \
        then one per update. Auto spaces them so today's requests last the rest of the match. API-Sports' free plan \
        (100 a day) only covers past seasons, so live matches need a paid plan.
        """))
    }

    static func apiSportsInterval(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.apiSportsInterval", "Update every"),
                     options: IPTVSettings.apiSportsIntervalChoices.map { seconds in
                         Option(label: LiveTVSettingsView.intervalLabel(seconds)) { s.apiSportsIntervalSeconds = seconds }
                     },
                     message: LiveTVText.string("livetv.settings.apiSportsIntervalInfo", """
                     How often API-Sports is asked while the stats are on screen. Auto spreads what's left of today's \
                     requests over the rest of the match: about every 2 minutes on 100 a day, every 30 seconds on a \
                     paid plan. A fixed time can use the day up during one match. ESPN is always once a minute.
                     """))
    }

    static func networkBuffer(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.networkBuffer", "Network buffer"),
                     options: IPTVSettings.networkBufferChoices.map { seconds in
                         Option(label: LiveTVSettingsView.secondsLabel(seconds)) { s.networkBufferSeconds = seconds }
                     },
                     message: LiveTVText.string("livetv.settings.networkBufferInfo", """
                     Seconds of video, not megabytes. The picture is kept at least this many seconds behind live, \
                     so a short drop in the connection is played through from what's already downloaded instead of stopping. \
                     Channels also take about that long to start.

                     0 seconds (off): no extra delay, the lowest delay behind live. \
                     With Buffer size on Large (18 seconds or more already), 3, 5 or 10 seconds change nothing.
                     """))
    }

    static func buffer(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.buffer", "Buffer size"), options: [
            Option(label: LiveTVText.string("livetv.settings.zeroLong", "Zero: no buffer, closest to live")) {
                s.bufferSize = .zero
            },
            Option(label: LiveTVText.string("livetv.settings.normalLong", "Normal: about 4–6 seconds behind live")) {
                s.bufferSize = .normal
            },
            Option(label: LiveTVText.string("livetv.settings.largeLong", "Large: 18 seconds or more behind live")) {
                s.bufferSize = .large
            },
        ], message: LiveTVText.string("livetv.settings.bufferInfo", """
        Measured in seconds of video, not megabytes: how much of the stream the player keeps downloaded ahead of \
        what you see.

        Zero: no startup wait and no cushion. The picture starts on the first piece the provider sends, as close \
        to live as the stream allows. Network buffer is ignored. Expect more brief stops on a weak connection; \
        after a stop the picture carries on from where it was (LIVE takes you back to the edge).

        Normal (default): the stream is cut at every keyframe, about every 1–2 seconds, and plays about three of \
        those pieces behind the provider. Channels start in a second or two and you're close to live, but a \
        connection that stalls for longer than a few seconds makes the picture stop and buffer.

        Large: pieces of about 4–6 seconds with at least 18 seconds held in hand. Channels take a few seconds \
        longer to start and you're 18 seconds or more behind live, but the connection can stall for that long \
        before the picture stops. Try it if a channel keeps buffering.
        """))
    }

    static func startup(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.startup", "When Live TV opens"), options: [
            Option(label: LiveTVText.string("livetv.startup.guideLong", "The guide, at the group shown last")) {
                s.startup = .guide
            },
            Option(label: LiveTVText.string("livetv.startup.favouritesLong", "The guide, at Favourites")) {
                s.startup = .favourites
            },
            Option(label: LiveTVText.string("livetv.startup.lastChannelLong", "The last channel watched, playing")) {
                s.startup = .lastChannel
            },
        ])
    }

    static func leftRight(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.leftRight", "Left and Right"), options: [
            Option(label: LiveTVText.string("livetv.settings.leftRightPreviousGuideLong",
                                            "Left: previous channel. Right: mini guide")) { s.playerLeftRight = .previousAndGuide },
            Option(label: LiveTVText.string("livetv.settings.leftRightGuidePreviousLong",
                                            "Left: mini guide. Right: previous channel")) { s.playerLeftRight = .guideAndPrevious },
            Option(label: LiveTVText.string("livetv.settings.leftRightSkipLong",
                                            "Left: back 10 seconds. Right: forward 30 seconds")) { s.playerLeftRight = .skip },
            Option(label: LiveTVText.string("livetv.settings.leftRightControlsLong",
                                            "Both: show the controls")) { s.playerLeftRight = .showControls },
        ])
    }

    static func frameRateMatching(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.frameRate", "Match frame rate"), options: [
            Option(label: LiveTVText.string("livetv.settings.frameRateAuto",
                                            "Auto: switch the TV to each channel's frame rate")) {
                s.frameRateMatching = .auto
            },
            Option(label: LiveTVText.string("livetv.settings.frameRateOffLong",
                                            "Off: keep the TV's current mode (faster channel changes)")) {
                s.frameRateMatching = .off
            },
        ])
    }

    static func deinterlacing(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.deinterlacing", "Deinterlacing"), options: [
            Option(label: LiveTVText.string("livetv.settings.auto", "Auto")) { s.deinterlacing = .auto },
            Option(label: LiveTVText.string("livetv.settings.software", "Software")) { s.deinterlacing = .software },
        ])
    }

    static func audioLanguage(_ s: IPTVSettings) -> LiveTVChoice {
        LiveTVChoice(title: LiveTVText.string("livetv.settings.preferredAudio", "Preferred audio"),
               options: [Option(label: LiveTVSettingsView.languageName(nil)) { s.preferredAudioLanguage = nil }]
                   + ["en", "de", "fr", "es", "it", "nl", "pt", "tr", "ar", "pl"].map { code in
                       Option(label: LiveTVSettingsView.languageName(code)) { s.preferredAudioLanguage = code }
                   })
    }
}

// MARK: - Styles and small views

/// Settings rows: transparent, white text; focused white with dark text,
/// scaled and lifted (`.sec.on`, `.row.on`).
struct LiveTVSettingsRowStyle: ButtonStyle {
    var radius: CGFloat
    var scale: CGFloat
    var selected: Bool
    /// False over video (the player's menu, Multiview's): white focus.
    var themed = true

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, radius: radius, scale: scale, selected: selected, themed: themed)
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let radius: CGFloat
        let scale: CGFloat
        let selected: Bool
        let themed: Bool
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? (themed ? Color.liveTVSelectionText : LiveTVTokens.Color.focusForeground) : .white)
                .background {
                    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                    if themed {
                        shape.liveTVSelectionFill(selected ? LiveTVTheme.shared.surface(0.1) : .clear,
                                                  focused: isFocused, shadowOpacity: 0.45, radius: 18, y: 16)
                    } else {
                        shape.liveTVFocusFill(isFocused ? Color.white : (selected ? LiveTVTokens.Color.white(0.1) : .clear),
                                              focused: isFocused, shadowOpacity: 0.45, radius: 18, y: 16)
                    }
                }
                .scaleEffect(isFocused ? scale : 1)
                .zIndex(isFocused ? 2 : 0)
                .animation(LiveTVTokens.focusSpring, value: isFocused)
        }
    }
}

/// The 56×32 switch: green on, grey off, knob slides.
struct LiveTVSwitch: View {
    var isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? LiveTVTokens.Color.success : Color(red: 120 / 255, green: 120 / 255, blue: 128 / 255).opacity(0.45))
            .frame(width: 56, height: 32)
            .overlay(alignment: .leading) {
                Circle().fill(.white)
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
                    .padding(.leading, isOn ? 27 : 3)
            }
            .animation(LiveTVTokens.ease(0.28), value: isOn)
            .accessibilityHidden(true)
    }
}
#endif
