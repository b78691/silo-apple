#if os(tvOS)
import SwiftUI

/// Rearrange the provider's groups for the guide sidebar.
///
/// Select a group to pick it up, press Up or Down to move it, Select again
/// to drop it. While a group is picked up the other rows are disabled, so
/// the focus engine has nowhere to go and the move is handled here (one
/// focus owner, as docs/tvos-focus.md asks). Back saves; Reset returns to
/// the provider's order.
struct LiveTVCategoryOrderView: View {
    let accountID: String
    var onDone: () -> Void

    @State private var categories: [LiveTVCategory] = []
    @State private var moving: String?
    @FocusState private var focus: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(LiveTVText.string("livetv.order.title", "Category order"))
                        .font(.liveTV(46, .bold)).tracking(-1)
                    Spacer()
                    Button {
                        LiveTVAccountStore.shared.setCategoryOrder([], accountID: accountID)
                        moving = nil
                        Task { await load() }
                    } label: {
                        LiveTVPillLabel(systemImage: "arrow.uturn.backward",
                                        title: LiveTVText.string("livetv.order.reset", "Reset to provider order"))
                    }
                    .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                    .focused($focus, equals: "★reset")
                    .disabled(moving != nil)
                }
                .frame(width: 1100)
                Text(moving == nil
                     ? LiveTVText.string("livetv.order.hint", "Select a group to move it. Favourites and All Channels always stay on top.")
                     : LiveTVText.string("livetv.order.moving", "Press Up or Down to move, Select to drop."))
                    .font(.liveTV(21))
                    .foregroundStyle(LiveTVTokens.Color.white(0.62))
                    .padding(.top, 14)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(categories.enumerated()), id: \.element.id) { index, category in
                                row(category, index: index)
                                    .id(category.id)
                            }
                        }
                        .padding(6)
                        .padding(.bottom, 120)
                    }
                    .scrollClipDisabled()
                    .onChange(of: categories.map(\.id)) { _, _ in
                        if let moving { proxy.scrollTo(moving, anchor: .center) }
                    }
                }
                .frame(width: 1100)
                .padding(.top, 30)
            }
            .padding(.leading, 88)
            .padding(.top, 120)
            .foregroundStyle(.white)
        }
        .onExitCommand {
            if moving != nil { moving = nil; save() } else { save(); onDone() }
        }
        .task { await load() }
    }

    private func row(_ category: LiveTVCategory, index: Int) -> some View {
        let isMoving = moving == category.id
        return Button {
            if isMoving { moving = nil; save() } else { moving = category.id }
        } label: {
            HStack(spacing: 18) {
                Image(systemName: isMoving ? "arrow.up.arrow.down" : "line.3.horizontal")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 28)
                Text(verbatim: "\(index + 1)")
                    .font(.liveTV(18, .semibold).monospacedDigit())
                    .opacity(0.55)
                    .frame(width: 44, alignment: .leading)
                Text(LiveTVAccountStore.shared.displayName(of: category)).font(.liveTV(22, isMoving ? .semibold : .medium)).lineLimit(1)
                Spacer()
                Text(verbatim: "\(category.channelCount)").font(.liveTV(18)).opacity(0.55)
            }
            .padding(.horizontal, 24)
            .frame(height: 64)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: isMoving ? 1.04 : 1.02, selected: isMoving))
        .focused($focus, equals: category.id)
        .disabled(moving != nil && !isMoving)
        .onMoveCommand { direction in
            guard isMoving else { return }
            switch direction {
            case .up: move(category.id, by: -1)
            case .down: move(category.id, by: 1)
            default: break
            }
        }
        .accessibilityLabel(Text(verbatim: "\(index + 1). \(LiveTVAccountStore.shared.displayName(of: category))"))
        .accessibilityHint(Text(isMoving ? LiveTVText.string("livetv.order.dropHint", "Select to drop")
                                : LiveTVText.string("livetv.order.pickHint", "Select to move")))
    }

    private func move(_ id: String, by delta: Int) {
        guard let from = categories.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(from + delta, 0), categories.count - 1)
        guard to != from else { return }
        withAnimation(LiveTVTokens.ease(0.25)) {
            let item = categories.remove(at: from)
            categories.insert(item, at: to)
        }
        focus = id
    }

    private func load() async {
        let provider = (try? await LiveTVStore.shared.categories(accountID: accountID)) ?? []
        categories = LiveTVAccountStore.applyOrder(LiveTVAccountStore.shared.categoryOrder(accountID),
                                                   to: provider, id: \.id)
        if focus == nil { focus = categories.first?.id }
    }

    private func save() {
        LiveTVAccountStore.shared.setCategoryOrder(categories.map(\.id), accountID: accountID)
    }
}
#endif
