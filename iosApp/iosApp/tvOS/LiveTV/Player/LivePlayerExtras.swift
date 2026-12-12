#if os(tvOS)
import SwiftUI

/// What you landed on after a zap: logo, number and name, the programme on
/// now with its progress, and what's next. Shown for a few seconds while the
/// controls are hidden.
struct LiveTVZapBanner: View {
    @Bindable var model: LivePlayerModel

    var body: some View {
        HStack(spacing: 24) {
            LiveTVChannelLogo(channel: model.channel, side: 84, cornerRadius: 18, monoSize: 21, holdsImage: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "\(model.channel.number) · \(LiveTVChannelStyle.displayName(model.channel.name))")
                    .font(.liveTV(20, .semibold))
                    .foregroundStyle(LiveTVTokens.Color.white(0.7))
                Text(model.programme?.title ?? LiveTVChannelStyle.displayName(model.channel.name))
                    .font(.liveTV(30, .bold))
                    .lineLimit(1)
                if let programme = model.programme {
                    HStack(spacing: 14) {
                        Text(LiveTVGuideFormat.range(programme.start, programme.stop))
                            .font(.liveTV(18).monospacedDigit())
                            .foregroundStyle(LiveTVTokens.Color.white(0.7))
                        LiveTVProgressBar(
                            fraction: LiveTVGuideLayout.progress(start: programme.start, stop: programme.stop, now: model.now),
                            height: 5, track: LiveTVTokens.Color.white(0.22)
                        )
                        .frame(width: 220)
                    }
                }
            }
            if let next = model.upNext {
                Rectangle().fill(LiveTVTokens.Color.white(0.15)).frame(width: 1, height: 70)
                VStack(alignment: .leading, spacing: 6) {
                    Text(LiveTVText.string("livetv.banner.next", "NEXT \(LiveTVGuideFormat.clock(next.start))"))
                        .font(.liveTV(15, .bold)).tracking(1.6)
                        .foregroundStyle(LiveTVTokens.Color.white(0.6))
                    Text(next.title).font(.liveTV(22, .semibold)).lineLimit(1)
                }
                .frame(maxWidth: 360, alignment: .leading)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 30)
        .padding(.vertical, 22)
        .frame(maxWidth: 1400)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.6))
        }
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 20)
        // The programme arrives a moment after the channel: let it fade in.
        .animation(LiveTVTokens.crossfade, value: model.programme?.start)
        .accessibilityElement(children: .combine)
    }
}

/// "Go to channel number": a 3×4 pad (1–9, delete, 0, Go) and the number
/// typed so far. Back cancels.
struct LiveTVNumberPad: View {
    var onGo: (Int) -> Void
    var onCancel: () -> Void

    @State private var digits = ""
    @FocusState private var focus: String?
    private static let maxDigits = 5

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "go"]

    var body: some View {
        VStack(spacing: 26) {
            Text(LiveTVText.string("livetv.number.title", "Go to channel"))
                .font(.liveTV(30, .bold))
            Text(digits.isEmpty ? "–" : digits)
                .font(.liveTV(64, .bold).monospacedDigit())
                .frame(height: 80)
                .contentTransition(.numericText())
                .animation(LiveTVTokens.crossfade, value: digits)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(130), spacing: 18), count: 3), spacing: 18) {
                ForEach(keys, id: \.self) { key in
                    Button { press(key) } label: { label(for: key) }
                        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white,
                                                      cornerRadius: 20, themed: false))
                        .focused($focus, equals: key)
                        .disabled(key == "go" && digits.isEmpty)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(44)
        .background {
            RoundedRectangle(cornerRadius: 32, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.7))
        }
        .shadow(color: .black.opacity(0.5), radius: 40, y: 30)
        .focusSection()
        .onExitCommand(perform: onCancel)
        .onAppear { focus = "1" }
    }

    @ViewBuilder
    private func label(for key: String) -> some View {
        Group {
            switch key {
            case "⌫": Image(systemName: "delete.left").font(.system(size: 28, weight: .semibold))
            case "go": Text(LiveTVText.string("livetv.number.go", "Go")).font(.liveTV(28, .bold))
            default: Text(key).font(.liveTV(36, .semibold).monospacedDigit())
            }
        }
        .frame(width: 130, height: 96)
    }

    private func press(_ key: String) {
        switch key {
        case "⌫":
            if !digits.isEmpty { digits.removeLast() }
        case "go":
            if let number = Int(digits) { onGo(number) }
        default:
            guard digits.count < Self.maxDigits else { return }
            digits += key
        }
    }
}
#endif
