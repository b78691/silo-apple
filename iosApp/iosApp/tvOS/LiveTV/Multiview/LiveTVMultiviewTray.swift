#if os(tvOS)
import SwiftUI

/// Multiview's "Add a channel" tray: a provider, then Favourites, Recent,
/// one of its groups or a search, then a row of channels with what's on.
/// Everything comes from the local cache; browsing it reaches no provider.
struct LiveTVMultiviewTray: View {
    let model: LiveTVMultiviewModel
    /// The account to open on (the picture being changed, or the selected one).
    var initialAccountID: String?
    var title: String
    /// A channel was picked.
    var onPick: (LiveTVChannel) -> Void
    /// A saved set was picked (it replaces the pictures).
    var onOpenSet: (LiveTVMultiviewSet) -> Void = { _ in }
    /// Save current set (nil: nothing on screen to save).
    var onSaveSet: (() -> Void)? = nil

    enum Source: Hashable {
        case favourites, recent, group(LiveTVGuideCategory), search(String), sets
    }

    private enum Focus: Hashable { case account(String), source(String), card(Int), set(String), saveSet }

    @State private var accountID: String?
    @State private var source: Source = .favourites
    @State private var channels: [LiveTVChannel] = []
    @State private var nowOn: [Int: LiveTVProgramme] = [:]
    @State private var loadedBatches: Set<Int> = []
    @State private var groups: [LiveTVGuideCategory] = []
    @State private var showGroups = false
    @State private var showSearch = false
    @State private var isLoading = false
    @State private var sources: [String: LiveTVStoreGuideSource] = [:]
    @State private var savedSets: [LiveTVMultiviewSet] = []
    /// A set Select was held on: Rename / Delete.
    @State private var heldSet: LiveTVMultiviewSet?
    @State private var renamingSet: LiveTVMultiviewSet?
    @FocusState private var focus: Focus?

    private let accounts = LiveTVAccountStore.shared.accounts
    private static let batch = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Text(title).font(.liveTV(30, .bold)).padding(.trailing, 18)
                ForEach(accounts) { account in
                    chip(id: .account(account.id), selected: account.id == accountID) {
                        HStack(spacing: 10) {
                            Text(account.name)
                            Text(connections(account.id)).font(.liveTV(17, .medium)).opacity(0.65)
                        }
                    } action: {
                        select(account: account.id)
                    }
                }
            }
            .focusSection()

            HStack(spacing: 16) {
                chip(id: .source("fav"), selected: source == .favourites) {
                    Label(LiveTVText.string("livetv.mv.favourites", "Favourites"), systemImage: "star.fill")
                } action: { source = .favourites }
                chip(id: .source("recent"), selected: source == .recent) {
                    Text(LiveTVText.string("livetv.mv.recent", "Recent"))
                } action: { source = .recent }
                chip(id: .source("groups"), selected: isGroup) {
                    HStack(spacing: 8) {
                        Text(groupTitle)
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .bold))
                    }
                } action: { showGroups = true }
                chip(id: .source("search"), selected: isSearch) {
                    Label(searchTitle, systemImage: "magnifyingglass")
                } action: { showSearch = true }
                chip(id: .source("sets"), selected: source == .sets) {
                    Label(LiveTVText.string("livetv.mv.savedSets", "Saved Sets"), systemImage: "square.grid.2x2")
                } action: { source = .sets }
            }
            .padding(.top, 20)
            .focusSection()

            cards
                .padding(.top, 26)
        }
        .padding(.horizontal, 72)
        .padding(.top, 30)
        .frame(width: 1920, height: 470, alignment: .topLeading)
        .background(
            Color(red: 13 / 255, green: 19 / 255, blue: 23 / 255)
                .overlay(alignment: .top) { Rectangle().fill(LiveTVTokens.Color.white(0.1)).frame(height: 1) }
                .shadow(color: .black.opacity(0.6), radius: 30, y: -30)
        )
        .foregroundStyle(.white)
        .task {
            await model.loadLimits()
            if accountID == nil { select(account: initialAccountID ?? accounts.first?.id) }
        }
        .task(id: loadKey) { await load() }
        .confirmationDialog(LiveTVText.string("livetv.mv.groups", "Groups"), isPresented: $showGroups,
                            titleVisibility: .visible) {
            ForEach(groups) { group in
                Button(group.name) { source = .group(group) }
            }
        }
        .fullScreenCover(isPresented: $showSearch) {
            LiveTVTextEntryView(title: LiveTVText.string("livetv.mv.searchTitle", "Search channels"),
                                prompt: LiveTVText.string("livetv.mv.searchPrompt", "Name or number")) { text in
                showSearch = false
                if let text, !text.isEmpty { source = .search(text) }
            }
        }
    }

    // MARK: Cards

    @ViewBuilder
    private var cards: some View {
        if source == .sets {
            setCards
        } else if channels.isEmpty {
            Text(isLoading ? LiveTVText.loading : emptyText)
                .font(.liveTV(24))
                .foregroundStyle(LiveTVTokens.Color.white(0.6))
                .frame(height: 214, alignment: .center)
                .focusable(false)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 22) {
                    ForEach(Array(channels.enumerated()), id: \.element.streamID) { index, channel in
                        card(channel, index: index)
                            .onAppear { loadNowOn(around: index) }
                    }
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 4)
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    private func card(_ channel: LiveTVChannel, index: Int) -> some View {
        let shown = model.isShown(channel)
        let programme = nowOn[channel.streamID]
        return Button { onPick(channel) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    LiveTVChannelLogo(channel: channel, side: 64, cornerRadius: 14, monoSize: 18)
                    Spacer()
                    if shown {
                        Label(LiveTVText.string("livetv.mv.onScreen", "On screen"), systemImage: "checkmark")
                            .font(.liveTV(14, .semibold))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(LiveTVTokens.Color.success))
                            .foregroundStyle(Color(red: 4 / 255, green: 33 / 255, blue: 13 / 255))
                    } else if let tag = qualityTag(channel) {
                        Text(verbatim: tag)
                            .font(.liveTV(14, .semibold))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.25)))
                    }
                }
                LiveTVScrollingText(text: "\(channel.number) · \(LiveTVChannelStyle.displayName(channel.name))",
                                    font: .liveTV(22, .bold))
                    .padding(.top, 14)
                Text(programme?.title ?? " ")
                    .font(.liveTV(18, .medium)).lineLimit(1).opacity(0.7)
                    .padding(.top, 4)
                LiveTVProgressBar(
                    fraction: programme.map { LiveTVGuideLayout.progress(start: $0.start, stop: $0.stop, now: Date()) } ?? 0,
                    height: 5, track: Color.gray.opacity(0.3), fill: LiveTVTokens.Color.live
                )
                .padding(.top, 10)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(width: 330, height: 214, alignment: .topLeading)
        }
        .buttonStyle(LiveTVFocusStyle(focusedScale: 1.06, cornerRadius: 18))
        .opacity(shown ? 0.5 : 1)
        .focused($focus, equals: .card(index))
    }

    // MARK: Saved sets

    private var setCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 22) {
                ForEach(savedSets) { set in
                    Button {
                        // Letting go of a held Select opens Rename / Delete, not the set.
                        guard !LiveTVSelectHoldCatcher.justHeld() else { return }
                        onOpenSet(set)
                    } label: { setCard(set) }
                        .buttonStyle(LiveTVFocusStyle(focusedScale: 1.06, cornerRadius: 18))
                        .focused($focus, equals: .set(set.id))
                }
                if let onSaveSet {
                    Button(action: onSaveSet) {
                        VStack(spacing: 12) {
                            Image(systemName: "square.and.arrow.down").font(.system(size: 30, weight: .semibold))
                            Text(LiveTVText.string("livetv.mv.saveCurrent", "Save current set")).font(.liveTV(20, .semibold))
                        }
                        .frame(width: 330, height: 214)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(LiveTVTokens.Color.white(0.3), style: StrokeStyle(lineWidth: 2, dash: [10, 8])))
                    }
                    .buttonStyle(LiveTVFocusStyle(background: .clear, focusedScale: 1.06, cornerRadius: 18))
                    .focused($focus, equals: .saveSet)
                }
                if savedSets.isEmpty && onSaveSet == nil {
                    Text(LiveTVText.string("livetv.mv.noSets", "No saved sets yet. Open the options on a picture to save one."))
                        .font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.6))
                        .frame(height: 214)
                }
            }
            .padding(.vertical, 20)
            .padding(.horizontal, 4)
        }
        .scrollClipDisabled()
        .focusSection()
        .background {
            LiveTVSelectHoldCatcher(isActive: heldSetCandidate != nil, onHold: { heldSet = heldSetCandidate })
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .confirmationDialog(heldSet?.name ?? "", isPresented: Binding(get: { heldSet != nil }, set: { if !$0 { heldSet = nil } }),
                            titleVisibility: .visible, presenting: heldSet) { set in
            Button(LiveTVText.string("livetv.catedit.rename", "Rename")) { renamingSet = set }
            Button(LiveTVText.string("livetv.mv.deleteSet", "Delete Set"), role: .destructive) {
                LiveTVSettings.shared.multiviewSets.removeAll { $0.id == set.id }
                savedSets = LiveTVSettings.shared.multiviewSets
            }
        }
        .fullScreenCover(item: $renamingSet) { set in
            LiveTVTextEntryView(title: LiveTVText.string("livetv.catedit.rename", "Rename"), prompt: set.name,
                                initial: set.name) { name in
                renamingSet = nil
                guard let name, !name.isEmpty else { return }
                var sets = LiveTVSettings.shared.multiviewSets
                if let i = sets.firstIndex(where: { $0.id == set.id }) { sets[i].name = String(name.prefix(40)) }
                LiveTVSettings.shared.multiviewSets = sets
                savedSets = sets
            }
        }
    }

    private var heldSetCandidate: LiveTVMultiviewSet? {
        guard heldSet == nil, renamingSet == nil, case .set(let id) = focus else { return nil }
        return savedSets.first { $0.id == id }
    }

    private func setCard(_ set: LiveTVMultiviewSet) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: [GridItem(.fixed(58), spacing: 6), GridItem(.fixed(58), spacing: 6)], spacing: 6) {
                ForEach(Array(set.channels.prefix(4).enumerated()), id: \.offset) { _, ref in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(liveTVHex: LiveTVChannelStyle.palette[Int(UInt(bitPattern: ref.streamID) % UInt(LiveTVChannelStyle.palette.count))]))
                        .frame(width: 58, height: 33)
                }
            }
            .frame(width: 122, alignment: .leading)
            Text(set.name).font(.liveTV(22, .bold)).lineLimit(1).padding(.top, 18)
            Text(LiveTVText.string("livetv.mv.setCount", "\(set.channels.count) channels"))
                .font(.liveTV(17)).opacity(0.65).padding(.top, 4)
        }
        .padding(22)
        .frame(width: 330, height: 214, alignment: .topLeading)
    }

    private func chip<Content: View>(id: Focus, selected: Bool, @ViewBuilder label: () -> Content,
                                   action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label()
                .font(.liveTV(21, .semibold))
                .padding(.horizontal, 24)
                .frame(height: 52)
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(selected ? 0.24 : 0.1),
                                      foreground: selected ? .white : LiveTVTokens.Color.white(0.85),
                                      cornerRadius: 26))
        .focused($focus, equals: id)
    }

    // MARK: Data

    private var loadKey: String {
        let kind: String
        switch source {
        case .favourites: kind = "fav"
        case .recent: kind = "recent"
        case .group(let g): kind = "group:" + g.id
        case .search(let text): kind = "search:" + text
        case .sets: kind = "sets"
        }
        return "\(accountID ?? "")#\(kind)"
    }

    private var isGroup: Bool { if case .group = source { return true } else { return false } }
    private var isSearch: Bool { if case .search = source { return true } else { return false } }

    private var groupTitle: String {
        if case .group(let g) = source { return g.name }
        return LiveTVText.string("livetv.mv.groups", "Groups")
    }

    private var searchTitle: String {
        if case .search(let text) = source { return "“\(text)”" }
        return LiveTVText.string("livetv.mv.search", "Search")
    }

    private var emptyText: String {
        switch source {
        case .favourites: return LiveTVText.string("livetv.mv.noFavourites", "No favourites on this provider yet.")
        case .recent: return LiveTVText.string("livetv.mv.noRecent", "Nothing watched on this provider yet.")
        case .group: return LiveTVText.string("livetv.mv.emptyGroup", "This group has no channels.")
        case .search: return LiveTVText.string("livetv.mv.noResults", "No channels match.")
        case .sets: return ""
        }
    }

    /// "2 of 5 in use", or "2 in use" before the limit is known.
    private func connections(_ accountID: String) -> String {
        let used = model.inUse(accountID: accountID)
        if let max = model.maxConnections[accountID] {
            return LiveTVText.string("livetv.mv.inUseOf", "\(used) of \(max) in use")
        }
        return LiveTVText.string("livetv.mv.inUse", "\(used) in use")
    }

    private func qualityTag(_ channel: LiveTVChannel) -> String? {
        guard let video = LiveTVFormatMemory.shared.format(accountID: channel.accountID, streamID: channel.streamID).video
        else { return nil }
        if video.hasPrefix("2160") { return "4K" }
        if video.hasPrefix("1080") || video.hasPrefix("720") { return "HD" }
        return nil
    }

    private func select(account id: String?) {
        guard let id, id != accountID else { return }
        accountID = id
        if sources[id] == nil { sources[id] = LiveTVStoreGuideSource(accountID: id) }
        if isGroup { source = .favourites }
    }

    private func load() async {
        guard let accountID, let guide = sources[accountID] else { return }
        isLoading = true
        defer { isLoading = false }
        let categories = await guide.categories()
        groups = categories.filter { !$0.isLocked && Self.isProviderGroup($0) }
        let list: [LiveTVChannel]
        switch source {
        case .favourites:
            list = await categories.first { $0.kind == .favourites }.asyncMap { await guide.channels(in: $0) } ?? []
        case .recent:
            list = await categories.first { $0.kind == .recent }.asyncMap { await guide.channels(in: $0) } ?? []
        case .group(let group):
            list = await guide.channels(in: group)
        case .search(let text):
            list = await guide.searchChannels(text, limit: 100)
        case .sets:
            savedSets = LiveTVSettings.shared.multiviewSets
            channels = []
            return
        }
        guard !Task.isCancelled else { return }
        channels = list
        nowOn = [:]
        loadedBatches = []
        loadNowOn(around: 0)
        if focus == nil || { if case .card = focus { return true } else { return false } }() {
            focus = list.isEmpty ? .source("fav") : .card(0)
        }
    }

    private static func isProviderGroup(_ category: LiveTVGuideCategory) -> Bool {
        switch category.kind {
        case .provider, .custom, .all: return true
        case .favourites, .recent: return false
        }
    }

    /// What's on, for the batch of cards around `index` (once per batch).
    private func loadNowOn(around index: Int) {
        let batchIndex = index / Self.batch
        guard !loadedBatches.contains(batchIndex), let accountID, let guide = sources[accountID] else { return }
        loadedBatches.insert(batchIndex)
        let slice = Array(channels.dropFirst(batchIndex * Self.batch).prefix(Self.batch))
        guard !slice.isEmpty else { return }
        Task {
            let now = Date()
            let listings = await guide.programmes(for: slice, from: now.addingTimeInterval(-6 * 3600),
                                                  to: now.addingTimeInterval(3600))
            guard self.accountID == accountID else { return }
            for channel in slice {
                if let p = listings[channel.guideKey]?.first(where: { $0.start <= now && now < $0.stop }) {
                    nowOn[channel.streamID] = p
                }
            }
        }
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}
#endif
