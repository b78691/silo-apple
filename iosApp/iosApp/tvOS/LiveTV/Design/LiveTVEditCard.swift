#if os(tvOS)
import SwiftUI

/// The hold-menu look (category, channel, game, account and set cards): a
/// dark rounded card over a dimmed screen, option rows with a round icon,
/// and the reorder controls.
extension View {
    func liveTVEditCard(padding: CGFloat = 24) -> some View {
        self
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: 32, y: 20)
            .focusSection()
    }
}

/// The screen behind a hold card: whatever was there, dimmed.
struct LiveTVEditScrim: View {
    var body: some View {
        LinearGradient(colors: [Color.black.opacity(0.62), Color.black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

/// A card's heading: an optional logo, the title and a line under it.
struct LiveTVEditHeader<Leading: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var leading: () -> Leading

    var body: some View {
        HStack(spacing: 16) {
            leading()
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.liveTV(26, .bold)).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.liveTV(17)).foregroundStyle(LiveTVTokens.Color.white(0.55)).lineLimit(1)
                }
            }
        }
        .padding(.bottom, 6)
    }
}

extension LiveTVEditHeader where Leading == EmptyView {
    init(title: String, subtitle: String?) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// One choice on a card: a round icon, a title, an optional line under it,
/// and an optional value on the right.
struct LiveTVEditOption<Field: Hashable>: View {
    var title: String
    var subtitle: String?
    var symbol: String
    var value: String?
    var destructive = false
    var width: CGFloat = 460
    var focus: FocusState<Field?>.Binding
    var field: Field
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.primary.opacity(0.1)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.liveTV(20, .semibold)).lineLimit(1)
                    if let subtitle {
                        Text(subtitle).font(.liveTV(14)).opacity(0.65).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(.liveTV(17).monospacedDigit()).opacity(0.6).lineLimit(1)
                }
            }
            .modifier(LiveTVDestructiveText(isOn: destructive))
            .padding(.horizontal, 18)
            .frame(width: width, height: subtitle == nil ? 60 : 70)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.03, selected: false))
        .focused(focus, equals: field)
    }
}

/// A thin line between groups of choices.
struct LiveTVEditDivider: View {
    var body: some View {
        Rectangle().fill(LiveTVTokens.Color.white(0.1)).frame(height: 1).padding(.horizontal, 4).padding(.vertical, 4)
    }
}

/// A pill button for a card's own actions (Save, Cancel, Delete…).
struct LiveTVEditButton<Field: Hashable>: View {
    enum Kind { case primary, plain, destructive }
    var title: String
    var kind: Kind = .plain
    var focus: FocusState<Field?>.Binding
    var field: Field
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.liveTV(19, .semibold)).padding(.horizontal, 28).frame(height: 54)
        }
        .modifier(Style(kind: kind))
        .focused(focus, equals: field)
    }

    private struct Style: ViewModifier {
        var kind: Kind
        func body(content: Content) -> some View {
            switch kind {
            case .primary: content.buttonStyle(LiveTVPrimaryStyle())
            case .plain: content.buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
            case .destructive:
                content.buttonStyle(LiveTVFocusStyle(background: Color(red: 1, green: 69.0 / 255, blue: 58.0 / 255), foreground: .white))
            }
        }
    }
}

/// Reorder's controls: where the item is now (1st of 22) with a bar, Send to
/// Top / Bottom, Up One / Down One and Done. The ends dim the buttons that
/// can't go further.
struct LiveTVReorderControls<Field: Hashable>: View {
    enum Move { case top, bottom, up, down }

    var title: String
    var subtitle: String
    var position: Int
    var total: Int
    /// After "of 6" at the top ("first under All Channels").
    var firstNote: String?
    var focus: FocusState<Field?>.Binding
    var fields: (top: Field, bottom: Field, up: Field, down: Field, done: Field)
    var onMove: (Move) -> Void
    var onDone: () -> Void
    /// A small extra action under Done ("Reset to Provider Order").
    var extra: (title: String, field: Field, action: () -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let total = max(total, 1)
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.liveTV(22, .bold))
            Text(subtitle).font(.liveTV(16)).foregroundStyle(LiveTVTokens.Color.white(0.55)).lineLimit(1)
                .padding(.top, 2)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(LiveTVOrdinal.string(position)).font(.liveTV(40, .heavy).monospacedDigit()).tracking(-1)
                    .contentTransition(.numericText())
                Text(position == 1 && firstNote != nil
                     ? LiveTVText.string("livetv.catedit.ofFirst", "of \(total) · \(firstNote ?? "")")
                     : LiveTVText.string("livetv.catedit.of", "of \(total)"))
                    .font(.liveTV(17)).foregroundStyle(LiveTVTokens.Color.white(0.55)).lineLimit(1)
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
                    button(LiveTVText.string("livetv.catedit.top", "Send to Top"), "arrow.up.to.line", fields.top,
                           enabled: position > 1) { onMove(.top) }
                    button(LiveTVText.string("livetv.catedit.bottom", "Send to Bottom"), "arrow.down.to.line", fields.bottom,
                           enabled: position < total) { onMove(.bottom) }
                }
                GridRow {
                    button(LiveTVText.string("livetv.catedit.up", "Up One"), "chevron.up", fields.up,
                           enabled: position > 1) { onMove(.up) }
                    button(LiveTVText.string("livetv.catedit.down", "Down One"), "chevron.down", fields.down,
                           enabled: position < total) { onMove(.down) }
                }
            }
            Button(action: onDone) {
                Text(LiveTVText.string("livetv.phone.done", "Done")).font(.liveTV(19, .semibold)).frame(width: 430, height: 54)
            }
            .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.16), foreground: .white))
            .focused(focus, equals: fields.done)
            .padding(.top, 12)
            if let extra {
                Button(action: extra.action) {
                    Text(extra.title).font(.liveTV(16, .semibold)).frame(width: 430, height: 44)
                }
                .buttonStyle(LiveTVFocusStyle(background: .clear, foreground: LiveTVTokens.Color.white(0.7)))
                .focused(focus, equals: extra.field)
                .padding(.top, 6)
            }
            Text(LiveTVText.string("livetv.catedit.saved", "Every move is saved as you go."))
                .font(.liveTV(14)).foregroundStyle(LiveTVTokens.Color.white(0.45))
                .padding(.top, 12)
        }
        .frame(width: 430, alignment: .leading)
        .animation(reduceMotion ? nil : LiveTVTokens.ease(0.25), value: position)
    }

    private func button(_ title: String, _ symbol: String, _ field: Field, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                Text(title).font(.liveTV(18, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: 210, height: 54)
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.1), foreground: .white))
        .focused(focus, equals: field)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    /// Where focus goes after a move: on from Send to Top to Down One (so
    /// repeated presses set 2nd, 3rd…), from Send to Bottom to Up One, and to
    /// the other way when a step reaches an end.
    static func focusAfter(_ move: Move, position: Int, total: Int,
                           fields: (top: Field, bottom: Field, up: Field, down: Field, done: Field)) -> Field? {
        guard total > 1 else { return fields.done }
        switch move {
        case .top: return fields.down
        case .bottom: return fields.up
        case .up: return position == 1 ? fields.down : nil
        case .down: return position == total ? fields.up : nil
        }
    }

    /// `list` with the item at `from` moved by `move`.
    static func moved<T>(_ list: [T], from: Int, _ move: Move) -> [T] {
        guard list.indices.contains(from) else { return list }
        let to: Int
        switch move {
        case .top: to = 0
        case .bottom: to = list.count - 1
        case .up: to = max(from - 1, 0)
        case .down: to = min(from + 1, list.count - 1)
        }
        guard to != from else { return list }
        var copy = list
        let item = copy.remove(at: from)
        copy.insert(item, at: to)
        return copy
    }
}

/// "1st", "2nd", "3rd", "11th".
enum LiveTVOrdinal {
    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter
    }()

    static func string(_ n: Int) -> String {
        formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
#endif
#if os(tvOS)
/// Red text for a destructive choice; others take the row style's colours.
struct LiveTVDestructiveText: ViewModifier {
    var isOn: Bool
    func body(content: Content) -> some View {
        if isOn { content.foregroundStyle(LiveTVTokens.Color.destructiveText) } else { content }
    }
}
#endif
