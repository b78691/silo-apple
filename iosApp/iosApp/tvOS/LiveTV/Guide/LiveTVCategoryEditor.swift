#if os(tvOS)
import SwiftUI

/// The guide's covers for Reorder / Rename: the PIN for a locked category
/// first, then the editor. One modifier, so the guide's long body stays
/// quick to type-check.
struct LiveTVCategoryEditing: ViewModifier {
    let accountID: String
    let categories: [LiveTVGuideCategory]
    @Binding var editing: LiveTVGuideCategory?
    @Binding var pinForEdit: LiveTVGuideCategory?
    var onClosed: (LiveTVGuideCategory, Bool) -> Void
    /// A group's Reorder Channels: runs once the card has gone.
    var onReorderChannels: (LiveTVGuideCategory) -> Void = { _ in }

    /// Unlocked: opens once the PIN screen has gone (one cover at a time).
    @State private var unlocked: LiveTVGuideCategory?
    @State private var reorderChannelsOf: LiveTVGuideCategory?

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $pinForEdit, onDismiss: {
                if let unlocked { editing = unlocked }
                unlocked = nil
            }) { category in
                LiveTVPINView(mode: .verify) { ok in
                    if ok { unlocked = category }
                    pinForEdit = nil
                }
            }
            .fullScreenCover(item: $editing, onDismiss: {
                if let group = reorderChannelsOf { onReorderChannels(group) }
                reorderChannelsOf = nil
            }) { category in
                LiveTVCategoryEditor(accountID: accountID, category: category, categories: categories,
                                     onReorderChannels: {
                                         reorderChannelsOf = category
                                         editing = nil
                                     }) { changed in
                    onClosed(category, changed)
                }
                .presentationBackground(.clear)
            }
    }
}

/// Holding Select on a category in the guide's sidebar: a card beside the
/// list with Reorder and Rename.
///
/// Reorder lifts the category out of the list: Send to Top (first under
/// Favourites, Recent, your groups and All Channels, which stay pinned),
/// Send to Bottom, Up One and Down One. Every move is saved as it happens,
/// in the same order Settings › Category order edits. Rename shows your own
/// name for a provider's category everywhere in Live TV and keeps the
/// provider's, so it can be put back; on one of your groups it renames the
/// group.
///
/// Shown over the guide (a clear full-screen cover), with its own copy of
/// the list: the guide's focus is left alone, and focus can't wander out of
/// the card.
struct LiveTVCategoryEditor: View {
    let accountID: String
    let category: LiveTVGuideCategory
    /// The sidebar as it was when Select was held.
    let categories: [LiveTVGuideCategory]
    /// One of your groups: Reorder Channels (the guide opens the channel card).
    var onReorderChannels: () -> Void = {}
    /// `true` when something changed (the guide re-reads its categories).
    var onClose: (Bool) -> Void

    private enum Stage { case menu, reorder, rename, confirmHide, confirmDelete }
    private enum Field: Hashable {
        case reorder, rename, top, bottom, up, down, done, name, save, providerName
        case openHere, lock, hide, reorderChannels, delete, yes, no
    }

    @State private var stage: Stage = .menu
    /// The provider's categories as the sidebar lists them; the one moving is in here.
    @State private var order: [LiveTVGuideCategory] = []
    /// Every provider category id in the saved order, hidden ones included.
    @State private var allIDs: [String] = []
    /// Provider names by category id (before any rename).
    @State private var providerNames: [String: String] = [:]
    @State private var name = ""
    @State private var changed = false
    /// Lock with no parental PIN yet: one is chosen first.
    @State private var settingPIN = false
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias G = LiveTVTokens.Guide

    private var isProvider: Bool {
        if case .provider = category.kind { return true }
        return false
    }

    /// Rows that keep their place: Favourites, Recent, your groups, All Channels.
    private var pinned: [LiveTVGuideCategory] {
        categories.filter { if case .provider = $0.kind { return false } else { return true } }
    }

    private var index: Int? { order.firstIndex { $0.id == category.id } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The guide shows through, dimmed; darker behind the list.
            LinearGradient(colors: [Color.black.opacity(0.62), Color.black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: LiveTVTokens.Color.backgroundBottom, location: 0), .init(color: LiveTVTokens.Color.backgroundBottom, location: 0.8), .init(color: LiveTVTokens.Color.backgroundBottom.opacity(0.85), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: G.pageMargin + G.sidebarWidth + 60)

            list
                .frame(width: G.sidebarWidth, height: 1080 - 150)
                .padding(.leading, G.pageMargin)
                .padding(.top, 110)

            card
                .frame(maxHeight: .infinity, alignment: .center)
                .padding(.leading, G.pageMargin + G.sidebarWidth + 56)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand {
            switch stage {
            case .rename, .confirmHide, .confirmDelete: show(.menu)
            case .menu, .reorder: onClose(changed)
            }
        }
        .task { await load() }
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(LiveTVText.categories).font(.liveTV(16, .bold)).tracking(2.2)
                    .foregroundStyle(LiveTVTokens.Color.white(0.6))
                Spacer()
                Text(LiveTVText.groupCount(categories.count)).font(.liveTV(16))
                    .foregroundStyle(LiveTVTokens.Color.white(0.5))
            }
            .padding(.horizontal, 20)
            .frame(height: G.toolbarHeight)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: G.categoryRowGap) {
                        ForEach(pinned) { row($0, pinned: true) }
                        if stage == .reorder {
                            HStack(spacing: 12) {
                                Text(t("livetv.catedit.yourOrder", "YOUR ORDER")).font(.liveTV(14, .bold)).tracking(2)
                                Rectangle().fill(LiveTVTokens.Color.white(0.14)).frame(height: 1)
                            }
                            .foregroundStyle(LiveTVTokens.Color.white(0.45))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .transition(.opacity)
                        }
                        ForEach(order) { row($0, pinned: false).id($0.id) }
                    }
                    .padding(.top, 14)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 160)
                }
                .scrollDisabled(true)
                .onAppear { proxy.scrollTo(category.id, anchor: .center) }
                .onChange(of: order.map(\.id)) { _, _ in
                    withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.3)) { proxy.scrollTo(category.id, anchor: .center) }
                }
                .onChange(of: stage) { _, _ in proxy.scrollTo(category.id, anchor: .center) }
            }
        }
    }

    private func row(_ c: LiveTVGuideCategory, pinned: Bool) -> some View {
        let held = c.id == category.id
        let lifted = held && stage != .menu
        let opacity: Double = held ? 1 : (stage == .reorder ? (pinned ? 0.42 : 1) : 0.38)
        return HStack(spacing: 12) {
            if lifted, stage == .reorder, let index {
                Text(verbatim: "\(index + 1)")
                    .font(.liveTV(15, .bold).monospacedDigit())
                    .foregroundStyle(Color.liveTVSelectionText)
                    .frame(minWidth: 28, minHeight: 28)
                    .padding(.horizontal, 4)
                    .background(Capsule().fill(LiveTVTheme.shared.selection.fill))
            }
            if c.kind == .favourites {
                Image(systemName: "star.fill").font(.system(size: 17))
            } else if c.kind == .recent {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 17))
            }
            Text(held && stage == .rename && !name.isEmpty ? name : c.name)
                .font(.liveTV(21, held ? .semibold : .medium))
                .lineLimit(1)
            if pinned && stage == .reorder {
                Image(systemName: "pin.fill").font(.system(size: 13)).opacity(0.8)
            }
            Spacer(minLength: 8)
            if lifted, stage == .reorder {
                Image(systemName: "line.3.horizontal").font(.system(size: 17, weight: .semibold)).opacity(0.8)
            } else {
                Text(verbatim: "\(c.count)").font(.liveTV(17).monospacedDigit()).opacity(0.55)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .foregroundStyle(held && !lifted ? Color.liveTVSelectionText : LiveTVTokens.Color.white(held ? 1 : 0.82))
        .background {
            let shape = RoundedRectangle(cornerRadius: G.categoryRowRadius, style: .continuous)
            if held && !lifted {
                shape.fill(LiveTVTheme.shared.selection.fill)
            } else if lifted {
                shape.fill(LiveTVTokens.Color.white(0.08))
                    .overlay(shape.strokeBorder(Color.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 18)
            }
        }
        .scaleEffect(held ? 1.04 : 1)
        .opacity(opacity)
        .zIndex(held ? 2 : 0)
    }

    // MARK: Card

    @ViewBuilder
    private var card: some View {
        Group {
            switch stage {
            case .menu: menuCard
            case .reorder: reorderCard
            case .rename: renameCard
            case .confirmHide: confirmCard(hide: true)
            case .confirmDelete: confirmCard(hide: false)
            }
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 32, y: 20)
        .focusSection()
    }

    private var menuCard: some View {
        let opensHere = LiveTVAccountStore.shared.startCategory(accountID) == category.id
        let locked = LiveTVAccountStore.shared.lockedCategories(accountID).contains(category.id)
        return VStack(alignment: .leading, spacing: 8) {
            Text(category.name).font(.liveTV(26, .bold)).lineLimit(1)
            Text(menuSubtitle).font(.liveTV(17)).foregroundStyle(LiveTVTokens.Color.white(0.55))
                .padding(.bottom, 6)
            if isProvider {
                option(t("livetv.catedit.reorder", "Reorder"),
                       t("livetv.catedit.reorderSub", "Send to the top, the bottom, or one step at a time"),
                       "arrow.up.arrow.down", .reorder) { show(.reorder) }
            } else {
                option(t("livetv.chedit.reorderChannels", "Reorder Channels"),
                       t("livetv.catedit.reorderChannelsSub", "Set the order inside this group"),
                       "arrow.up.arrow.down", .reorderChannels) { onReorderChannels() }
            }
            option(t("livetv.catedit.rename", "Rename"),
                   t("livetv.catedit.renameSub", "Show your own name in the guide"),
                   "pencil", .rename) { show(.rename) }
            option(opensHere ? t("livetv.catedit.opensHere", "Opens Here") : t("livetv.catedit.openHere", "Open Live TV Here"),
                   opensHere ? t("livetv.catedit.opensHereSub", "Select to stop starting here")
                       : t("livetv.catedit.openHereSub", "Start on this category every time"),
                   opensHere ? "checkmark.circle.fill" : "house", .openHere) { toggleOpenHere() }
            if isProvider {
                option(locked ? t("livetv.catedit.unlock", "Unlock") : t("livetv.catedit.lock", "Lock"),
                       locked ? t("livetv.catedit.unlockSub", "Opens without the parental PIN")
                           : t("livetv.catedit.lockSub", "Needs the parental PIN to open"),
                       locked ? "lock.open" : "lock", .lock) { toggleLock(locked: locked) }
                option(t("livetv.catedit.hide", "Hide"), t("livetv.catedit.hideSub", "Take it out of the guide (undo in Settings)"),
                       "eye.slash", .hide) { show(.confirmHide) }
            } else {
                LiveTVEditDivider()
                LiveTVEditOption(title: t("livetv.catedit.delete", "Delete Group"),
                                 subtitle: t("livetv.catedit.deleteSub", "Its channels aren't deleted"),
                                 symbol: "trash", destructive: true, focus: $focus, field: Field.delete) { show(.confirmDelete) }
            }
        }
        .frame(width: 460, alignment: .leading)
        .fullScreenCover(isPresented: $settingPIN) {
            LiveTVPINView(mode: .set) { saved in
                settingPIN = false
                if saved { lock() }
            }
        }
    }

    private func confirmCard(hide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LiveTVEditHeader(title: hide ? t("livetv.catedit.hideTitle", "Hide “\(category.name)”?")
                                : t("livetv.catedit.deleteTitle", "Delete “\(category.name)”?"),
                             subtitle: hide ? t("livetv.catedit.hideNote", "Show it again from Settings › Channels.")
                                : t("livetv.catedit.deleteNote", "The group goes. Its channels stay in their own categories."))
            HStack(spacing: 12) {
                LiveTVEditButton(title: t("livetv.entry.cancel", "Cancel"), focus: $focus, field: Field.no) { show(.menu) }
                LiveTVEditButton(title: hide ? t("livetv.catedit.hide", "Hide") : t("livetv.catedit.delete", "Delete Group"),
                                 kind: .destructive, focus: $focus, field: Field.yes) {
                    hide ? hideCategory() : deleteGroup()
                }
            }
            .padding(.top, 10)
        }
        .frame(width: 520, alignment: .leading)
    }

    // MARK: More actions

    private func toggleOpenHere() {
        let store = LiveTVAccountStore.shared
        let opensHere = store.startCategory(accountID) == category.id
        store.setStartCategory(opensHere ? nil : category.id, accountID: accountID)
        changed = true
        onClose(true)
    }

    /// Unlocking needs nothing more (the PIN was asked for to open this card
    /// on a locked category); locking needs a PIN to exist.
    private func toggleLock(locked: Bool) {
        if locked {
            var ids = LiveTVAccountStore.shared.lockedCategories(accountID)
            ids.remove(category.id)
            LiveTVAccountStore.shared.setLockedCategories(ids, accountID: accountID)
            onClose(true)
        } else if LiveTVKeychain.shared.parentalPIN == nil {
            settingPIN = true
        } else {
            lock()
        }
    }

    private func lock() {
        var ids = LiveTVAccountStore.shared.lockedCategories(accountID)
        ids.insert(category.id)
        LiveTVAccountStore.shared.setLockedCategories(ids, accountID: accountID)
        onClose(true)
    }

    private func hideCategory() {
        var ids = LiveTVAccountStore.shared.hiddenCategories(accountID)
        ids.insert(category.id)
        LiveTVAccountStore.shared.setHiddenCategories(ids, accountID: accountID)
        if LiveTVAccountStore.shared.startCategory(accountID) == category.id {
            LiveTVAccountStore.shared.setStartCategory(nil, accountID: accountID)
        }
        onClose(true)
    }

    private func deleteGroup() {
        guard case .custom(let id) = category.kind else { return }
        LiveTVAccountStore.shared.deleteCustomGroup(id, accountID: accountID)
        onClose(true)
    }

    private var menuSubtitle: String {
        let channels = LiveTVText.channelCount(category.count)
        if let index, isProvider { return "\(channels) · " + t("livetv.catedit.inOrder", "\(Self.ordinal(index + 1)) in your order") }
        if case .custom = category.kind { return "\(channels) · " + t("livetv.catedit.yourGroup", "your group") }
        return channels
    }

    private func option(_ title: String, _ subtitle: String, _ symbol: String, _ field: Field,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(Color.primary.opacity(0.1)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.liveTV(21, .semibold))
                    Text(subtitle).font(.liveTV(15)).opacity(0.65).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(width: 460, height: 76)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.03, selected: false))
        .focused($focus, equals: field)
    }

    private var reorderCard: some View {
        let position = (index ?? 0) + 1
        let total = max(order.count, 1)
        return VStack(alignment: .leading, spacing: 0) {
            Text(t("livetv.catedit.reorder", "Reorder")).font(.liveTV(22, .bold))
            Text(category.name).font(.liveTV(16)).foregroundStyle(LiveTVTokens.Color.white(0.55)).lineLimit(1)
                .padding(.top, 2)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Self.ordinal(position)).font(.liveTV(40, .heavy).monospacedDigit()).tracking(-1)
                    .contentTransition(.numericText())
                Text(position == 1
                     ? t("livetv.catedit.ofFirst", "of \(total) · first under All Channels")
                     : t("livetv.catedit.of", "of \(total)"))
                    .font(.liveTV(17)).foregroundStyle(LiveTVTokens.Color.white(0.55))
            }
            .padding(.top, 14)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(LiveTVTokens.Color.white(0.14))
                    Capsule().fill(Color.white)
                        .frame(width: max(proxy.size.width * CGFloat(position) / CGFloat(total), 8))
                }
            }
            .frame(height: 5)
            .padding(.top, 10)
            .padding(.bottom, 18)

            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    moveButton(t("livetv.catedit.top", "Send to Top"), "arrow.up.to.line", .top, enabled: position > 1) { sendToTop() }
                    moveButton(t("livetv.catedit.bottom", "Send to Bottom"), "arrow.down.to.line", .bottom,
                               enabled: position < total) { sendToBottom() }
                }
                GridRow {
                    moveButton(t("livetv.catedit.up", "Up One"), "chevron.up", .up, enabled: position > 1) { step(-1) }
                    moveButton(t("livetv.catedit.down", "Down One"), "chevron.down", .down, enabled: position < total) { step(1) }
                }
            }
            Button { onClose(changed) } label: {
                Text(t("livetv.phone.done", "Done")).font(.liveTV(19, .semibold))
                    .frame(width: 430, height: 54)
            }
            .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.16), foreground: .white))
            .focused($focus, equals: .done)
            .padding(.top, 12)
            Text(t("livetv.catedit.saved", "Every move is saved as you go."))
                .font(.liveTV(14)).foregroundStyle(LiveTVTokens.Color.white(0.45))
                .padding(.top, 12)
        }
        .frame(width: 430, alignment: .leading)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.25), value: position)
    }

    private func moveButton(_ title: String, _ symbol: String, _ field: Field, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                Text(title).font(.liveTV(18, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: 210, height: 54)
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.1), foreground: .white))
        .focused($focus, equals: field)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private var renameCard: some View {
        let providerName = providerNames[category.id]
        return VStack(alignment: .leading, spacing: 14) {
            Text(t("livetv.catedit.rename", "Rename")).font(.liveTV(24, .bold))
            TextField(providerName ?? category.name, text: $name)
                .font(.liveTV(24))
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { focus = .save }
                .focused($focus, equals: .name)
                .frame(width: 520)
            if let providerName, isProvider {
                Text(t("livetv.catedit.providerName", "Provider's name: \(providerName)"))
                    .font(.liveTV(15)).foregroundStyle(LiveTVTokens.Color.white(0.5)).lineLimit(1)
            }
            HStack(spacing: 12) {
                Button { saveName(name) } label: {
                    Text(t("livetv.entry.save", "Save")).font(.liveTV(19, .semibold)).padding(.horizontal, 30).frame(height: 54)
                }
                .buttonStyle(LiveTVPrimaryStyle())
                .focused($focus, equals: .save)
                if isProvider, providerName != nil {
                    Button { saveName("") } label: {
                        Text(t("livetv.catedit.useProvider", "Use Provider's Name")).font(.liveTV(19, .semibold))
                            .padding(.horizontal, 26).frame(height: 54)
                    }
                    .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                    .focused($focus, equals: .providerName)
                }
            }
            .padding(.top, 6)
            .focusSection()
        }
        .frame(width: 520, alignment: .leading)
    }

    // MARK: Actions

    private func show(_ next: Stage) {
        withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.25)) { stage = next }
        switch next {
        case .menu: focusSoon(isProvider ? .reorder : .reorderChannels)
        case .confirmHide, .confirmDelete: focusSoon(.no)
        case .reorder: focusSoon(order.count > 1 ? ((index ?? 0) == 0 ? .down : .top) : .done)
        case .rename:
            name = category.name
            focusSoon(.name)
        }
    }

    /// Focus to a control that appears (or is enabled) in this same update.
    private func focusSoon(_ field: Field) {
        Task { @MainActor in
            await Task.yield()
            focus = field
        }
    }

    private func sendToTop() {
        move(to: 0)
        // Then Down One, again and again, sets it 2nd, 3rd…
        focusSoon(order.count > 1 ? .down : .done)
    }

    private func sendToBottom() {
        move(to: order.count - 1)
        focusSoon(order.count > 1 ? .up : .done)
    }

    private func step(_ delta: Int) {
        guard let from = index else { return }
        move(to: from + delta)
        // At an end the pressed button switches off: focus goes to the other way.
        let now = index ?? 0
        if delta < 0, now == 0 { focusSoon(.down) }
        if delta > 0, now == order.count - 1 { focusSoon(.up) }
    }

    private func move(to target: Int) {
        guard let from = index, !order.isEmpty else { return }
        let to = min(max(target, 0), order.count - 1)
        guard to != from else { return }
        withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.3)) {
            let item = order.remove(at: from)
            order.insert(item, at: to)
        }
        saveOrder()
    }

    /// The sidebar's groups in their new order, then the ones it doesn't
    /// show (hidden, or locked and hidden) where they were.
    private func saveOrder() {
        let visible = order.map(\.id)
        let shown = Set(visible)
        LiveTVAccountStore.shared.setCategoryOrder(visible + allIDs.filter { !shown.contains($0) }, accountID: accountID)
        changed = true
    }

    private func saveName(_ text: String) {
        let accounts = LiveTVAccountStore.shared
        switch category.kind {
        case .provider(let id):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isProviders = trimmed == providerNames[id]
            accounts.setCategoryName(isProviders ? nil : trimmed, categoryID: id, accountID: accountID)
        case .custom(let id):
            accounts.renameCustomGroup(id, to: text, accountID: accountID)
        default:
            return
        }
        changed = true
        onClose(true)
    }

    private func load() async {
        order = categories.filter { if case .provider = $0.kind { return true } else { return false } }
        focusSoon(isProvider ? .reorder : .reorderChannels)
        let accounts = LiveTVAccountStore.shared
        let stored = (try? await LiveTVStore.shared.categories(accountID: accountID)) ?? []
        providerNames = Dictionary(stored.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        allIDs = LiveTVAccountStore.applyOrder(accounts.categoryOrder(accountID), to: stored, id: \.id).map(\.id)
    }

    // MARK: Text

    /// "1st", "2nd", "3rd", "11th", "22nd".
    static func ordinal(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        formatter.locale = .current
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private func t(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        LiveTVText.string(key, value)
    }
}
#endif
