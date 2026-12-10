#if os(tvOS)
import SwiftUI

/// The screens Settings › Channels opens for the user's channel edits.
enum LiveTVChannelEditor: Identifiable, Equatable {
    case hidden(accountID: String)
    case groups(accountID: String)
    case favouritesOrder(accountID: String)
    case customGuide(accountID: String)

    var id: String {
        switch self {
        case .hidden(let id): return "hidden.\(id)"
        case .groups(let id): return "groups.\(id)"
        case .favouritesOrder(let id): return "favourites.\(id)"
        case .customGuide(let id): return "guide.\(id)"
        }
    }
}

/// A full-screen list in the Settings style with a title and a note.
private struct LiveTVEditScreen<Content: View>: View {
    var title: String
    var note: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.liveTV(46, .bold)).tracking(-1)
                Text(note).font(.liveTV(21)).foregroundStyle(LiveTVTokens.Color.white(0.62)).padding(.top, 14)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) { content() }
                        .padding(6)
                        .padding(.bottom, 120)
                }
                .scrollClipDisabled()
                .frame(width: 1100)
                .padding(.top, 30)
            }
            .padding(.leading, 88)
            .padding(.top, 120)
            .foregroundStyle(.white)
        }
    }
}

/// One channel as a settings row: logo, number, name, and a trailing view.
private struct LiveTVChannelRow<Trailing: View>: View {
    var channel: LiveTVChannel
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 18) {
            LiveTVChannelLogo(channel: channel, side: 48, cornerRadius: 10, monoSize: 13)
            Text(verbatim: "\(channel.number)").font(.liveTV(18, .semibold).monospacedDigit()).opacity(0.55)
                .frame(width: 60, alignment: .leading)
            LiveTVScrollingText(text: LiveTVChannelStyle.displayName(channel.name), font: .liveTV(22, .medium))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 24)
        .frame(height: 68)
    }
}

// MARK: - Hidden channels

/// Channels hidden one by one from the guide; switch one on to show it again.
struct LiveTVHiddenChannelsView: View {
    let accountID: String
    var onDone: () -> Void

    @State private var channels: [LiveTVChannel] = []
    @State private var hidden: Set<Int> = []

    var body: some View {
        LiveTVEditScreen(title: LiveTVText.string("livetv.hidden.title", "Hidden channels"),
                         note: LiveTVText.string("livetv.hidden.note",
                                                 "Hide a channel from the guide with ⋯ › Hide channel. Switch one on to show it again.")) {
            if channels.isEmpty {
                Text(LiveTVText.string("livetv.hidden.empty", "No hidden channels."))
                    .font(.liveTV(22)).opacity(0.6).frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            ForEach(channels) { channel in
                Button {
                    let show = hidden.contains(channel.streamID)
                    LiveTVAccountStore.shared.setChannelHidden(channel.streamID, !show, accountID: accountID)
                    if show { hidden.remove(channel.streamID) } else { hidden.insert(channel.streamID) }
                } label: {
                    LiveTVChannelRow(channel: channel) { LiveTVSwitch(isOn: !hidden.contains(channel.streamID)) }
                }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false))
            }
        }
        .onExitCommand(perform: onDone)
        .task {
            let ids = LiveTVAccountStore.shared.hiddenChannels(accountID)
            hidden = ids
            channels = (try? await LiveTVStore.shared.channels(accountID: accountID, streamIDs: ids.sorted())) ?? []
        }
    }
}

// MARK: - My groups

/// The user's own groups: rename, take channels out, delete. Channels are
/// added from the guide (⋯ › Add to a group).
struct LiveTVMyGroupsView: View {
    let accountID: String
    var onDone: () -> Void

    @State private var groups: [LiveTVCustomGroup] = []
    @State private var actionsFor: LiveTVCustomGroup?
    @State private var renaming: LiveTVCustomGroup?
    @State private var editing: LiveTVCustomGroup?

    var body: some View {
        LiveTVEditScreen(title: LiveTVText.string("livetv.groups.title", "My groups"),
                         note: LiveTVText.string("livetv.groups.note",
                                                 "Add channels from the guide with ⋯ › Add to a group. Your groups appear after Favourites.")) {
            if groups.isEmpty {
                Text(LiveTVText.string("livetv.groups.empty", "No groups yet."))
                    .font(.liveTV(22)).opacity(0.6).frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            ForEach(groups) { group in
                Button { actionsFor = group } label: {
                    HStack {
                        Text(group.name).font(.liveTV(22, .medium)).lineLimit(1)
                        Spacer()
                        Text(LiveTVText.channelCount(group.streamIDs.count)).font(.liveTV(18)).opacity(0.6)
                        Image(systemName: "chevron.right").font(.system(size: 15, weight: .bold)).opacity(0.6)
                    }
                    .padding(.horizontal, 24)
                    .frame(height: 68)
                }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false))
            }
        }
        .onExitCommand(perform: onDone)
        .onAppear(perform: reload)
        .confirmationDialog(actionsFor?.name ?? "",
                            isPresented: Binding(get: { actionsFor != nil }, set: { if !$0 { actionsFor = nil } }),
                            titleVisibility: .visible, presenting: actionsFor) { group in
            Button(LiveTVText.string("livetv.groups.channels", "Edit channels")) { editing = group }
            Button(LiveTVText.string("livetv.groups.rename", "Rename")) { renaming = group }
            Button(LiveTVText.string("livetv.groups.delete", "Delete group"), role: .destructive) {
                LiveTVAccountStore.shared.setCustomGroups(groups.filter { $0.id != group.id }, accountID: accountID)
                reload()
            }
        }
        .fullScreenCover(item: $renaming) { group in
            LiveTVTextEntryView(title: LiveTVText.string("livetv.groups.rename", "Rename"),
                                prompt: group.name, initial: group.name) { name in
                renaming = nil
                guard let name, !name.isEmpty else { return }
                var updated = groups
                if let index = updated.firstIndex(where: { $0.id == group.id }) {
                    updated[index].name = String(name.prefix(40))
                    LiveTVAccountStore.shared.setCustomGroups(updated, accountID: accountID)
                }
                reload()
            }
        }
        .fullScreenCover(item: $editing, onDismiss: reload) { group in
            LiveTVGroupMembersView(accountID: accountID, group: group) { editing = nil }
        }
    }

    private func reload() {
        groups = LiveTVAccountStore.shared.customGroups(accountID)
    }
}

/// A group's channels with a switch each; switching one off takes it out.
private struct LiveTVGroupMembersView: View {
    let accountID: String
    let group: LiveTVCustomGroup
    var onDone: () -> Void

    @State private var channels: [LiveTVChannel] = []
    @State private var members: Set<Int> = []

    var body: some View {
        LiveTVEditScreen(title: group.name,
                         note: LiveTVText.string("livetv.groups.membersNote", "Switch a channel off to take it out of the group.")) {
            ForEach(channels) { channel in
                Button {
                    let member = !members.contains(channel.streamID)
                    LiveTVAccountStore.shared.setChannel(channel.streamID, inGroup: group.id, member, accountID: accountID)
                    if member { members.insert(channel.streamID) } else { members.remove(channel.streamID) }
                } label: {
                    LiveTVChannelRow(channel: channel) { LiveTVSwitch(isOn: members.contains(channel.streamID)) }
                }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false))
            }
        }
        .onExitCommand(perform: onDone)
        .task {
            members = Set(group.streamIDs)
            channels = (try? await LiveTVStore.shared.channels(accountID: accountID, streamIDs: group.streamIDs)) ?? []
        }
    }
}

// MARK: - Favourites order

/// Reorder Favourites: select a channel to pick it up, Up/Down to move it,
/// Select again to drop it (the same pattern as Category order).
struct LiveTVFavouritesOrderView: View {
    let accountID: String
    var onDone: () -> Void

    @State private var channels: [LiveTVChannel] = []
    @State private var moving: Int?
    @FocusState private var focus: Int?

    var body: some View {
        LiveTVEditScreen(title: LiveTVText.string("livetv.favOrder.title", "Favourites order"),
                         note: moving == nil
                            ? LiveTVText.string("livetv.favOrder.hint", "Select a channel to move it.")
                            : LiveTVText.string("livetv.order.moving", "Press Up or Down to move, Select to drop.")) {
            if channels.isEmpty {
                Text(LiveTVText.string("livetv.favOrder.empty", "No favourites yet."))
                    .font(.liveTV(22)).opacity(0.6).frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            ForEach(channels) { channel in
                let isMoving = moving == channel.streamID
                Button {
                    if isMoving { moving = nil; save() } else { moving = channel.streamID }
                } label: {
                    LiveTVChannelRow(channel: channel) {
                        Image(systemName: isMoving ? "arrow.up.arrow.down" : "line.3.horizontal")
                            .font(.system(size: 20, weight: .semibold))
                    }
                }
                .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: isMoving ? 1.04 : 1.02, selected: isMoving))
                .focused($focus, equals: channel.streamID)
                .disabled(moving != nil && !isMoving)
                .onMoveCommand { direction in
                    guard isMoving else { return }
                    switch direction {
                    case .up: move(channel.streamID, by: -1)
                    case .down: move(channel.streamID, by: 1)
                    default: break
                    }
                }
            }
        }
        .onExitCommand {
            if moving != nil { moving = nil; save() } else { onDone() }
        }
        .task {
            let ids = LiveTVAccountStore.shared.favourites(accountID)
            channels = (try? await LiveTVStore.shared.channels(accountID: accountID, streamIDs: ids)) ?? []
            focus = channels.first?.streamID
        }
    }

    private func move(_ id: Int, by delta: Int) {
        guard let from = channels.firstIndex(where: { $0.streamID == id }) else { return }
        let to = min(max(from + delta, 0), channels.count - 1)
        guard to != from else { return }
        withAnimation(LiveTVTokens.ease(0.25)) {
            let item = channels.remove(at: from)
            channels.insert(item, at: to)
        }
        focus = id
    }

    /// Keeps favourites the list doesn't show (a channel gone from the
    /// lineup) at the end, so nothing is lost.
    private func save() {
        let shown = channels.map(\.streamID)
        let rest = LiveTVAccountStore.shared.favourites(accountID).filter { !shown.contains($0) }
        LiveTVAccountStore.shared.setFavouritesOrder(shown + rest, accountID: accountID)
    }
}
#endif
