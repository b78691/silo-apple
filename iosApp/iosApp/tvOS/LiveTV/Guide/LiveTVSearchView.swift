#if os(tvOS)
import SwiftUI

/// Search across the account's channels and guide, using tvOS's own search
/// keyboard. Everything is read from the cache on the Apple TV: no request
/// reaches the provider. Results come a moment after typing pauses.
///
/// A channel plays live. A programme on now plays live, one that has ended
/// plays from the archive where the channel keeps one, and one still to come
/// sets (or clears) a reminder.
struct LiveTVSearchView: View {
    let source: LiveTVGuideSource
    var onPlay: (LiveTVChannel, LiveTVProgramme?, _ fromStart: Bool) -> Void
    var onClose: () -> Void
    /// A channel's hold card offers Add to Multiview.
    var canMultiview = false
    var onMultiview: (LiveTVChannel) -> Void = { _ in }
    /// Something was changed from a channel's card (favourite, group, number).
    var onChanged: () -> Void = {}
    /// Demo mode (screenshots): a search already typed.
    var initialQuery = ""

    @FocusState private var focusedChannel: Int?
    @State private var channelEdit: LiveTVChannelEditorRequest?
    @State private var groupChannel: LiveTVChannel?
    @State private var newGroupChannel: LiveTVChannel?
    @State private var query = ""
    @State private var channels: [LiveTVChannel] = []
    @State private var nowOn: [String: LiveTVProgramme] = [:]
    @State private var programmes: [(channel: LiveTVChannel, programme: LiveTVProgramme)] = []
    @State private var isSearching = false
    @State private var searchedFor = ""
    private let reminders = LiveTVReminders.shared

    var body: some View {
        // The backdrop sits behind the whole stack, not just the results:
        // tvOS draws the search field and keyboard in a see-through bar above
        // the results, and with the backdrop on the results alone the guide
        // showed through that bar, under the keyboard's letters.
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 44) {
                    if !channels.isEmpty { channelSection }
                    if !programmes.isEmpty { programmeSection }
                    if channels.isEmpty, programmes.isEmpty { emptyState }
                }
                .padding(.horizontal, 88)
                .padding(.vertical, 40)
                .animation(LiveTVTokens.crossfade, value: searchedFor)
            }
            .background(Color.clear)
            .toolbarBackground(.hidden, for: .navigationBar)
            .searchable(text: $query, prompt: Text(LiveTVText.string("livetv.search.prompt", "Channels and programmes")))
        }
        .background(LiveTVTokens.backgroundGradient.ignoresSafeArea())
        .presentationBackground { LiveTVTokens.backgroundGradient.ignoresSafeArea() }
        // White text on the dark backdrop, whatever the Apple TV's appearance.
        .preferredColorScheme(.dark)
        .foregroundStyle(.white)
        .onExitCommand(perform: onClose)
        .task(id: query) { await search() }
        .onAppear { if !initialQuery.isEmpty, query.isEmpty { query = initialQuery } }
        .background {
            LiveTVSelectHoldCatcher(isActive: heldChannel != nil, onHold: { if let channel = heldChannel { openCard(channel) } })
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .modifier(LiveTVChannelEditing(request: $channelEdit, isFavourite: { source.isFavourite($0) },
                                       canMultiview: canMultiview, onAction: cardAction,
                                       onClosed: { changed in if changed { refresh() } }))
        .modifier(LiveTVSearchGroupPicker(source: source, groupChannel: $groupChannel, newGroupChannel: $newGroupChannel,
                                          onChanged: { refresh() }))
    }

    // MARK: A channel's card

    private var heldChannel: LiveTVChannel? {
        guard channelEdit == nil, let id = focusedChannel else { return nil }
        return channels.first { $0.streamID == id }
    }

    private func openCard(_ channel: LiveTVChannel) {
        channelEdit = LiveTVChannelEditorRequest(accountID: source.accountID, context: .search, channel: channel, channels: [channel])
    }

    private func cardAction(_ action: LiveTVChannelEditAction, _ channel: LiveTVChannel) {
        switch action {
        case .watch: onPlay(channel, nil, false)
        case .favourite:
            source.setFavourite(channel, !source.isFavourite(channel))
            onChanged()
        case .addToGroup: groupChannel = channel
        case .multiview: onMultiview(channel)
        case .rename, .hide: break
        }
    }

    /// Results again (a new number shows), and the guide behind catches up.
    private func refresh() {
        onChanged()
        Task { await search(immediately: true) }
    }

    // MARK: Searching

    private func search(immediately: Bool = false) async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            channels = []; programmes = []; nowOn = [:]; searchedFor = ""
            return
        }
        // Wait for a pause in typing; a newer key cancels this search.
        if !immediately { try? await Task.sleep(nanoseconds: 300_000_000) }
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        let now = Date()
        let foundChannels = await source.searchChannels(text, limit: 30)
        let foundProgrammes = await source.searchProgrammes(text, now: now, limit: 60)
        let airing = await source.programmes(for: foundChannels, from: now, to: now.addingTimeInterval(60))
        guard !Task.isCancelled else { return }
        channels = foundChannels
        programmes = foundProgrammes.map { (channel: $0.0, programme: $0.1) }
        nowOn = airing.compactMapValues { list in list.first { $0.isAiring(at: now) } }
        searchedFor = text
    }

    // MARK: Channels

    private var channelSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            sectionTitle(LiveTVText.string("livetv.search.channels", "CHANNELS"))
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(channels) { channel in
                        Button {
                            // Letting go of a held Select opens the card, not the channel.
                            guard !LiveTVSelectHoldCatcher.justHeld() else { return }
                            onPlay(channel, nil, false)
                        } label: { channelCard(channel) }
                            .buttonStyle(LiveTVSettingsRowStyle(radius: 20, scale: 1.05, selected: false))
                            .focused($focusedChannel, equals: channel.streamID)
                    }
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 4)
            }
            .scrollClipDisabled()
        }
    }

    private func channelCard(_ channel: LiveTVChannel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                LiveTVChannelLogo(channel: channel, side: 64, cornerRadius: 14, monoSize: 17)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(channel.number)").font(.liveTV(17, .semibold).monospacedDigit()).opacity(0.6)
                    LiveTVScrollingText(text: LiveTVChannelStyle.displayName(channel.name), font: .liveTV(22, .semibold))
                }
            }
            Text(nowOn[channel.guideKey]?.title ?? " ")
                .font(.liveTV(18))
                .opacity(0.7)
                .lineLimit(1)
        }
        .padding(20)
        .frame(width: 380, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LiveTVTokens.Color.white(0.06)))
    }

    // MARK: Programmes

    private var programmeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(LiveTVText.string("livetv.search.programmes", "PROGRAMMES"))
            LazyVStack(spacing: 6) {
                ForEach(programmes, id: \.programme.self) { item in
                    programmeRow(item.channel, item.programme)
                }
            }
        }
    }

    private func programmeRow(_ channel: LiveTVChannel, _ programme: LiveTVProgramme) -> some View {
        let now = Date()
        let status = LiveTVGuideLayout.status(start: programme.start, stop: programme.stop, now: now)
        let reminded = reminders.isSet(accountID: channel.accountID, streamID: channel.streamID, start: programme.start)
        let replayable = LiveTVPlaybackRequest.catchUpAvailable(channel: channel, programme: programme, now: now)
        return Button {
            switch status {
            case .upcoming: reminders.toggle(channel: channel, programme: programme)
            case .live: onPlay(channel, programme, false)
            case .past: onPlay(channel, programme, replayable)
            }
        } label: {
            HStack(spacing: 22) {
                LiveTVChannelLogo(channel: channel, side: 56, cornerRadius: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(programme.title).font(.liveTV(23, .semibold)).lineLimit(1)
                    Text(verbatim: "\(LiveTVChannelStyle.displayName(channel.name)) · \(Self.when(programme, now: now))")
                        .font(.liveTV(18)).opacity(0.65).lineLimit(1)
                }
                Spacer(minLength: 12)
                statusTag(status, reminded: reminded, replayable: replayable)
            }
            .padding(.horizontal, 22)
            .frame(height: 88)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.02, selected: false))
    }

    @ViewBuilder
    private func statusTag(_ status: LiveTVGuideLayout.Status, reminded: Bool, replayable: Bool) -> some View {
        switch status {
        case .live:
            LiveTVStatusPill(kind: .live)
        case .upcoming:
            Label(reminded ? LiveTVText.string("livetv.search.reminderSet", "Reminder set")
                  : LiveTVText.string("livetv.search.remind", "Remind me"),
                  systemImage: reminded ? "bell.fill" : "bell")
                .font(.liveTV(18, .semibold))
        case .past:
            if replayable { LiveTVStatusPill(kind: .catchUp) }
        }
    }

    /// "Now", "Today 21:00", "Tomorrow 06:00", "Mon 7 Dec, 21:00".
    static func when(_ p: LiveTVProgramme, now: Date) -> String {
        if p.isAiring(at: now) {
            return LiveTVText.string("livetv.search.nowUntil", "Now, until \(LiveTVGuideFormat.clock(p.stop))")
        }
        let calendar = Calendar.current
        let time = LiveTVGuideFormat.clock(p.start)
        if calendar.isDateInToday(p.start) { return LiveTVText.today + " " + time }
        if calendar.isDateInTomorrow(p.start) { return LiveTVText.tomorrow + " " + time }
        if calendar.isDateInYesterday(p.start) { return LiveTVText.yesterday + " " + time }
        return p.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)
            .locale(AppLanguage.formattingLocale)) + ", " + time
    }

    // MARK: Pieces

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.liveTV(16, .bold)).tracking(2).foregroundStyle(LiveTVTokens.Color.white(0.6))
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 14) {
            if isSearching {
                ProgressView().tint(.white)
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 44, weight: .semibold)).opacity(0.5)
                Text(searchedFor.isEmpty
                     ? LiveTVText.string("livetv.search.hint", "Search the guide by channel or programme name.")
                     : LiveTVText.string("livetv.search.none", "Nothing matches \u{201C}\(searchedFor)\u{201D}."))
                    .font(.liveTV(24, .medium))
                    .opacity(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
        .foregroundStyle(.white)
    }
}
#endif
#if os(tvOS)
/// Add to a Group… from a search result's card: the user's groups, or a new one.
struct LiveTVSearchGroupPicker: ViewModifier {
    let source: LiveTVGuideSource
    @Binding var groupChannel: LiveTVChannel?
    @Binding var newGroupChannel: LiveTVChannel?
    var onChanged: () -> Void

    func body(content: Content) -> some View {
        let store = LiveTVAccountStore.shared
        return content
            .confirmationDialog(LiveTVText.string("livetv.more.addToGroup", "Add to a group…"),
                                isPresented: Binding(get: { groupChannel != nil }, set: { if !$0 { groupChannel = nil } }),
                                titleVisibility: .visible, presenting: groupChannel) { channel in
                ForEach(store.customGroups(source.accountID)) { group in
                    Button(group.name) {
                        store.setChannel(channel.streamID, inGroup: group.id, true, accountID: source.accountID)
                        onChanged()
                    }
                }
                Button(LiveTVText.string("livetv.group.new", "New group…")) { newGroupChannel = channel }
            }
            .fullScreenCover(item: $newGroupChannel) { channel in
                LiveTVTextEntryView(title: LiveTVText.string("livetv.group.newTitle", "New group"),
                                    prompt: LiveTVText.string("livetv.group.namePrompt", "Football, Kids, News…")) { name in
                    newGroupChannel = nil
                    guard let name, !name.isEmpty else { return }
                    let group = store.addCustomGroup(named: name, accountID: source.accountID)
                    store.setChannel(channel.streamID, inGroup: group.id, true, accountID: source.accountID)
                    onChanged()
                }
            }
    }
}
#endif
