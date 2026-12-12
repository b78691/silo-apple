#if os(tvOS)
import SwiftUI

/// What a channel's hold card was opened for.
struct LiveTVChannelEditorRequest: Identifiable {
    enum Context {
        /// The guide's channel column, in this category.
        case guide(LiveTVGuideCategory)
        case search
    }

    let id = UUID()
    var accountID: String
    var context: Context
    /// The channel held; nil picks one first (a group's Reorder Channels).
    var channel: LiveTVChannel?
    /// The category's rows, in the guide's order (for Reorder).
    var channels: [LiveTVChannel]

    var category: LiveTVGuideCategory? {
        if case .guide(let category) = context { return category }
        return nil
    }
}

/// What the card hands back to the screen it was opened from (once it has gone).
enum LiveTVChannelEditAction {
    case watch, rename, favourite, addToGroup, hide, multiview
}

/// Holding Select on a channel (its number, logo or name in the guide, or a
/// search result): a card of what can be done to it, without opening it.
///
/// Reorder moves it inside the category it was held in (each category keeps
/// its own order; Favourites and your groups their own lists); Channel Number
/// sets the number the guide shows and the number pad tunes to, swapping
/// with any channel that had it. In Recent the card can take it out of Recent
/// or clear the list.
struct LiveTVChannelEditor: View {
    let request: LiveTVChannelEditorRequest
    var isFavourite: Bool
    var canMultiview: Bool
    var onAction: (LiveTVChannelEditAction, LiveTVChannel) -> Void
    /// `true` when something changed (the screen re-reads its rows).
    var onClose: (Bool) -> Void

    private enum Stage { case menu, pick, reorder, number, clearRecent }
    private enum Field: Hashable {
        case option(String), pick(Int), top, bottom, up, down, done, reset, key(String), save, providerNumber, yes, no
    }

    @State private var stage: Stage = .menu
    @State private var order: [LiveTVChannel] = []
    @State private var channel: LiveTVChannel?
    @State private var digits = ""
    @State private var providerNumbers: [Int: Int] = [:]
    @State private var names: [Int: String] = [:]
    @State private var changed = false
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias G = LiveTVTokens.Guide
    private let accounts = LiveTVAccountStore.shared
    private static let listWidth: CGFloat = 600
    private static let reorderFields: (top: Field, bottom: Field, up: Field, down: Field, done: Field) =
        (.top, .bottom, .up, .down, .done)

    private var showsList: Bool { request.category != nil }
    private var index: Int? { channel.flatMap { c in order.firstIndex { $0.streamID == c.streamID } } }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVEditScrim()
            if showsList {
                LiveTVTokens.Color.backgroundBottom
                    .frame(width: G.pageMargin + Self.listWidth + 40)
                    .ignoresSafeArea()
                list
                    .frame(width: Self.listWidth, height: 1080 - 150)
                    .padding(.leading, G.pageMargin)
                    .padding(.top, 110)
                card
                    .frame(maxHeight: .infinity, alignment: .center)
                    .padding(.leading, G.pageMargin + Self.listWidth + 56)
            } else {
                card.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand { back() }
        .task { await load() }
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(request.category?.name ?? "").font(.liveTV(16, .bold)).tracking(2.2)
                .foregroundStyle(LiveTVTokens.Color.white(0.6))
                .textCase(.uppercase)
                .padding(.horizontal, 20)
                .frame(height: G.toolbarHeight)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(order, id: \.streamID) { row($0).id($0.streamID) }
                    }
                    .padding(.top, 14)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 200)
                }
                .scrollDisabled(stage != .pick)
                .onAppear { scroll(proxy) }
                .onChange(of: order.map(\.streamID)) { _, _ in
                    withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.3)) { scroll(proxy) }
                }
                .onChange(of: channel?.streamID) { _, _ in scroll(proxy) }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        if let id = channel?.streamID { proxy.scrollTo(id, anchor: .center) }
    }

    @ViewBuilder
    private func row(_ c: LiveTVChannel) -> some View {
        if stage == .pick {
            Button { pick(c) } label: { rowLabel(c, held: false, lifted: false) }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.03, selected: false))
                .focused($focus, equals: .pick(c.streamID))
        } else {
            let held = c.streamID == channel?.streamID
            rowLabel(c, held: held && stage != .reorder, lifted: held && stage == .reorder)
                .opacity(held || stage == .reorder ? 1 : 0.38)
        }
    }

    private func rowLabel(_ c: LiveTVChannel, held: Bool, lifted: Bool) -> some View {
        HStack(spacing: 14) {
            if lifted, let index {
                Text(verbatim: "\(index + 1)")
                    .font(.liveTV(15, .bold).monospacedDigit())
                    .foregroundStyle(Color.liveTVSelectionText)
                    .frame(minWidth: 28, minHeight: 28)
                    .padding(.horizontal, 4)
                    .background(Capsule().fill(LiveTVTheme.shared.selection.fill))
            }
            Text(verbatim: "\(c.number)").font(.liveTV(18, .semibold).monospacedDigit()).opacity(0.55)
                .frame(width: 52, alignment: .leading)
            LiveTVChannelLogo(channel: c, side: 46, cornerRadius: 11, monoSize: 13)
            Text(LiveTVChannelStyle.displayName(c.name)).font(.liveTV(21, .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            if lifted {
                Image(systemName: "line.3.horizontal").font(.system(size: 17, weight: .semibold)).opacity(0.8)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: Self.listWidth - 12, height: 66)
        .foregroundStyle(held ? Color.liveTVSelectionText : .white)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            if held {
                shape.fill(LiveTVTheme.shared.selection.fill)
            } else if lifted {
                shape.fill(LiveTVTokens.Color.white(0.08))
                    .overlay(shape.strokeBorder(Color.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 18)
            } else {
                shape.fill(LiveTVTokens.Color.white(0.05))
            }
        }
        .scaleEffect(held || lifted ? 1.03 : 1)
        .zIndex(held || lifted ? 2 : 0)
    }

    // MARK: Card

    @ViewBuilder
    private var card: some View {
        Group {
            switch stage {
            case .menu: menuCard
            case .pick: pickCard
            case .reorder: reorderCard
            case .number: numberCard
            case .clearRecent: clearRecentCard
            }
        }
        .liveTVEditCard()
    }

    @ViewBuilder
    private var menuCard: some View {
        if let channel {
            VStack(alignment: .leading, spacing: 8) {
                LiveTVEditHeader(title: LiveTVChannelStyle.displayName(channel.name), subtitle: menuSubtitle(channel)) {
                    LiveTVChannelLogo(channel: channel, side: 56, cornerRadius: 13, monoSize: 15)
                }
                ForEach(menuOptions(channel), id: \.id) { option in
                    if option.id == "divider" {
                        LiveTVEditDivider()
                    } else {
                        LiveTVEditOption(title: option.title, subtitle: option.subtitle, symbol: option.symbol,
                                         value: option.value, focus: $focus, field: .option(option.id),
                                         action: option.action)
                    }
                }
            }
            .frame(width: 460, alignment: .leading)
        }
    }

    private func menuSubtitle(_ channel: LiveTVChannel) -> String {
        var parts = ["\(channel.number)"]
        if let category = request.category {
            if category.kind == .recent {
                parts.append(t("livetv.chedit.inRecent", "in Recent"))
            } else {
                parts.append(category.name)
                if let index { parts.append(t("livetv.chedit.inCategory", "\(LiveTVOrdinal.string(index + 1)) here")) }
            }
        }
        return parts.joined(separator: " · ")
    }

    private struct Option {
        var id: String
        var title = ""
        var subtitle: String?
        var symbol = ""
        var value: String?
        var action: () -> Void = {}
        static let divider = Option(id: "divider")
    }

    private func menuOptions(_ channel: LiveTVChannel) -> [Option] {
        let favourite = Option(id: "favourite",
                               title: isFavourite ? t("livetv.more.unfavourite", "Remove from Favourites")
                                   : t("livetv.more.favourite", "Add to Favourites"),
                               symbol: isFavourite ? "star.slash" : "star") { act(.favourite) }
        let number = Option(id: "number", title: t("livetv.chedit.number", "Channel Number"),
                            subtitle: t("livetv.chedit.numberSub", "What the number pad tunes to"),
                            symbol: "number", value: "\(channel.number)") { show(.number) }
        let group = Option(id: "group", title: t("livetv.chedit.addToGroup", "Add to a Group…"), symbol: "plus") { act(.addToGroup) }
        switch request.context {
        case .search:
            var options = [
                Option(id: "watch", title: t("livetv.chedit.watch", "Watch"), symbol: "play.fill") { act(.watch) },
                favourite, group,
            ]
            if canMultiview {
                options.append(Option(id: "multiview", title: t("livetv.chedit.multiview", "Add to Multiview"),
                                      symbol: "square.grid.2x2") { act(.multiview) })
            }
            options.append(number)
            return options
        case .guide(let category):
            if category.kind == .recent {
                return [
                    Option(id: "removeRecent", title: t("livetv.chedit.removeRecent", "Remove from Recent"), symbol: "xmark") {
                        accounts.removeRecent(channel.streamID, accountID: request.accountID)
                        onClose(true)
                    },
                    Option(id: "clearRecent", title: t("livetv.chedit.clearRecent", "Clear Recent"),
                           subtitle: t("livetv.chedit.clearRecentSub", "Empties the whole list"), symbol: "trash") {
                        show(.clearRecent)
                    },
                    .divider, number, favourite,
                ]
            }
            return [
                Option(id: "reorder", title: t("livetv.chedit.reorder", "Reorder in \(category.name)"),
                       subtitle: t("livetv.chedit.reorderSub", "Each category keeps its own channel order"),
                       symbol: "arrow.up.arrow.down") { show(.reorder) },
                number,
                Option(id: "rename", title: t("livetv.more.rename", "Rename"), symbol: "pencil") { act(.rename) },
                favourite, group,
                Option(id: "hide", title: t("livetv.chedit.hide", "Hide Channel"), symbol: "eye.slash") { act(.hide) },
            ]
        }
    }

    private var pickCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            LiveTVEditHeader(title: t("livetv.chedit.reorderChannels", "Reorder Channels"),
                             subtitle: request.category?.name)
            Text(t("livetv.chedit.pickHint", "Pick the channel to move."))
                .font(.liveTV(18)).foregroundStyle(LiveTVTokens.Color.white(0.6))
        }
        .frame(width: 430, alignment: .leading)
    }

    @ViewBuilder
    private var reorderCard: some View {
        if let channel {
            LiveTVReorderControls(
                title: t("livetv.catedit.reorder", "Reorder"),
                subtitle: LiveTVChannelStyle.displayName(channel.name) + (request.category.map { " · " + $0.name } ?? ""),
                position: (index ?? 0) + 1, total: order.count, firstNote: nil,
                focus: $focus, fields: Self.reorderFields,
                onMove: move, onDone: { onClose(changed) },
                extra: canReset
                    ? (title: t("livetv.chedit.reset", "Reset to Provider Order"), field: Field.reset, action: resetOrder)
                    : nil
            )
        }
    }

    private var canReset: Bool {
        guard let category = request.category, let key = LiveTVStoreGuideSource.channelOrderKey(category) else { return false }
        return !accounts.channelOrder(request.accountID, categoryID: key).isEmpty || changed
    }

    @ViewBuilder
    private var numberCard: some View {
        if let channel {
            let provider = providerNumbers[channel.streamID]
            VStack(alignment: .leading, spacing: 0) {
                LiveTVEditHeader(title: t("livetv.chedit.number", "Channel Number"),
                                 subtitle: LiveTVChannelStyle.displayName(channel.name)
                                    + (provider.map { " · " + t("livetv.chedit.providerNumber", "provider's number \($0)") } ?? ""))
                HStack(spacing: 10) {
                    ForEach(0..<max(4, digits.count), id: \.self) { i in
                        let digit = i < digits.count ? String(Array(digits)[i]) : "–"
                        Text(digit)
                            .font(.liveTV(44, .heavy).monospacedDigit())
                            .foregroundStyle(i < digits.count ? Color.white : LiveTVTokens.Color.white(0.25))
                            .frame(width: 70, height: 86)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(LiveTVTokens.Color.white(i == digits.count ? 0.16 : 0.08)))
                    }
                }
                .padding(.top, 8)
                Text(numberNote)
                    .font(.liveTV(15))
                    .foregroundStyle(numberHolder != nil ? LiveTVTokens.Color.warning : LiveTVTokens.Color.white(0.5))
                    .frame(height: 22, alignment: .leading)
                    .padding(.top, 10)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(96), spacing: 10), count: 3), spacing: 10) {
                    ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "clear"], id: \.self) { key in
                        Button { press(key) } label: { keyLabel(key) }
                            .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.1), foreground: .white,
                                                          cornerRadius: 14, themed: false))
                            .focused($focus, equals: .key(key))
                    }
                }
                .padding(.top, 14)
                HStack(spacing: 12) {
                    LiveTVEditButton(title: t("livetv.entry.save", "Save"), kind: .primary, focus: $focus, field: Field.save) {
                        saveNumber(Int(digits))
                    }
                    .disabled(Int(digits) == nil)
                    LiveTVEditButton(title: t("livetv.chedit.useProvider", "Use Provider's Number"), focus: $focus,
                                     field: Field.providerNumber) { saveNumber(nil) }
                }
                .padding(.top, 18)
                .focusSection()
            }
            .frame(width: 420, alignment: .leading)
        }
    }

    @ViewBuilder
    private func keyLabel(_ key: String) -> some View {
        Group {
            switch key {
            case "⌫": Image(systemName: "delete.left").font(.system(size: 22, weight: .semibold))
            case "clear": Text(t("livetv.chedit.clear", "Clear")).font(.liveTV(18, .semibold))
            default: Text(key).font(.liveTV(28, .semibold).monospacedDigit())
            }
        }
        .frame(width: 96, height: 60)
    }

    /// Another channel answering to the number typed, if any.
    private var numberHolder: Int? {
        guard let number = Int(digits), let me = channel?.streamID else { return nil }
        let numbers = accounts.channelNumbers(request.accountID)
        return providerNumbers.keys.sorted().first { $0 != me && (numbers[$0] ?? providerNumbers[$0]) == number }
    }

    private var numberNote: String {
        guard let holder = numberHolder, let number = Int(digits) else {
            return t("livetv.chedit.numberNote", "Shown in the guide and used by the number pad.")
        }
        let name = LiveTVChannelStyle.displayName(names[holder] ?? "")
        return t("livetv.chedit.numberTaken", "\(number) is \(name). Saving swaps their numbers.")
    }

    private var clearRecentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            LiveTVEditHeader(title: t("livetv.chedit.clearTitle", "Clear Recent?"),
                             subtitle: t("livetv.chedit.clearSub", "The channels stay; only the list empties."))
            HStack(spacing: 12) {
                LiveTVEditButton(title: t("livetv.entry.cancel", "Cancel"), focus: $focus, field: Field.no) { show(.menu) }
                LiveTVEditButton(title: t("livetv.chedit.clear", "Clear"), kind: .destructive, focus: $focus, field: Field.yes) {
                    accounts.clearRecent(request.accountID)
                    onClose(true)
                }
            }
            .padding(.top, 10)
        }
        .frame(width: 460, alignment: .leading)
    }

    // MARK: Actions

    private func show(_ next: Stage) {
        withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.25)) { stage = next }
        switch next {
        case .menu: focusSoon(firstOption)
        case .pick: focusSoon(order.first.map { .pick($0.streamID) } ?? .option("none"))
        case .reorder:
            let position = (index ?? 0) + 1
            focusSoon(order.count <= 1 ? .done : (position == 1 ? .down : .top))
        case .number:
            digits = ""
            focusSoon(.key("1"))
        case .clearRecent: focusSoon(.no)
        }
    }

    private var firstOption: Field {
        guard let channel, let first = menuOptions(channel).first(where: { $0.id != "divider" }) else { return .done }
        return .option(first.id)
    }

    private func focusSoon(_ field: Field) {
        Task { @MainActor in
            await Task.yield()
            focus = field
        }
    }

    private func back() {
        switch stage {
        case .menu, .pick: onClose(changed)
        case .reorder: request.channel == nil ? show(.pick) : onClose(changed)
        case .number, .clearRecent: show(.menu)
        }
    }

    private func act(_ action: LiveTVChannelEditAction) {
        guard let channel else { return }
        onAction(action, channel)
    }

    private func pick(_ c: LiveTVChannel) {
        channel = c
        show(.reorder)
    }

    private func move(_ move: LiveTVReorderControls<Field>.Move) {
        guard let from = index else { return }
        withAnimation(reduceMotion ? nil : LiveTVTokens.ease(0.3)) {
            order = LiveTVReorderControls<Field>.moved(order, from: from, move)
        }
        saveOrder()
        if let next = LiveTVReorderControls<Field>.focusAfter(move, position: (index ?? 0) + 1, total: order.count,
                                                               fields: Self.reorderFields) {
            focusSoon(next)
        }
    }

    /// Saved where that kind of list keeps its order; channels the rows
    /// don't show (hidden, locked) keep their places after them.
    private func saveOrder() {
        guard let category = request.category else { return }
        let ids = order.map(\.streamID)
        let shown = Set(ids)
        let account = request.accountID
        switch category.kind {
        case .favourites:
            accounts.setFavouritesOrder(ids + accounts.favourites(account).filter { !shown.contains($0) }, accountID: account)
        case .custom(let groupID):
            var groups = accounts.customGroups(account)
            if let i = groups.firstIndex(where: { $0.id == groupID }) {
                groups[i].streamIDs = ids + groups[i].streamIDs.filter { !shown.contains($0) }
                accounts.setCustomGroups(groups, accountID: account)
            }
        case .provider, .all:
            if let key = LiveTVStoreGuideSource.channelOrderKey(category) {
                accounts.setChannelOrder(ids, categoryID: key, accountID: account)
            }
        case .recent:
            return
        }
        changed = true
    }

    private func resetOrder() {
        guard let category = request.category, let key = LiveTVStoreGuideSource.channelOrderKey(category) else { return }
        accounts.setChannelOrder([], categoryID: key, accountID: request.accountID)
        onClose(true)
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": if !digits.isEmpty { digits.removeLast() }
        case "clear": digits = ""
        default:
            guard digits.count < 5 else { return }
            if digits.isEmpty && key == "0" { return }
            digits += key
        }
    }

    private func saveNumber(_ number: Int?) {
        guard let channel else { return }
        accounts.assignChannelNumber(number, streamID: channel.streamID, providerNumbers: providerNumbers,
                                     accountID: request.accountID)
        onClose(true)
    }

    private func load() async {
        order = request.channels
        channel = request.channel
        show(request.channel == nil ? .pick : .menu)
        let all = (try? await LiveTVStore.shared.allChannels(accountID: request.accountID)) ?? []
        providerNumbers = Dictionary(all.map { ($0.streamID, $0.number) }, uniquingKeysWith: { first, _ in first })
        let renamed = accounts.channelNames(request.accountID)
        names = Dictionary(all.map { ($0.streamID, renamed[$0.streamID] ?? $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private func t(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        LiveTVText.string(key, value)
    }
}

/// The covers for a channel's hold card, on whichever screen opened it. The
/// action chosen runs once the card has gone (one cover at a time).
struct LiveTVChannelEditing: ViewModifier {
    @Binding var request: LiveTVChannelEditorRequest?
    var isFavourite: (LiveTVChannel) -> Bool
    var canMultiview: Bool
    var onAction: (LiveTVChannelEditAction, LiveTVChannel) -> Void
    var onClosed: (_ changed: Bool) -> Void

    @State private var pending: (LiveTVChannelEditAction, LiveTVChannel)?
    @State private var changed = false

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $request, onDismiss: {
            let action = pending
            pending = nil
            onClosed(changed)
            changed = false
            if let action { onAction(action.0, action.1) }
        }) { request in
            LiveTVChannelEditor(request: request, isFavourite: request.channel.map(isFavourite) ?? false,
                                canMultiview: canMultiview,
                                onAction: { action, channel in
                                    pending = (action, channel)
                                    self.request = nil
                                },
                                onClose: { changed in
                                    self.changed = changed
                                    self.request = nil
                                })
            .presentationBackground(.clear)
        }
    }
}
#endif
