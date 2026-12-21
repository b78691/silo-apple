#if os(tvOS)
import SwiftUI

/// One line of text (a channel name) that, when it doesn't fit, scrolls
/// sideways while its control is focused, so the whole name can be read:
/// it rests at the start, runs through, and comes round again with a gap.
/// Unfocused, too short to need it, with "Scroll long channel names" off
/// or with Reduce Motion on, it is the usual truncated line.
///
/// Only the focused control scrolls, so at most one animates at a time, and
/// nothing ticks until it has rested there for `pause`: running through rows
/// with long names used to start a new per-frame animation on each one.
struct LiveTVScrollingText: View {
    var text: String
    var font: Font
    /// nil: scrolls while the nearest focusable control around it has focus.
    /// Set it where the name belongs to a row whose focus is elsewhere (the
    /// guide's channel column, a Multiview picture's outline).
    var isActive: Bool? = nil

    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fullWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var startedAt = Date()
    /// The rest at the start is over and the text is moving.
    @State private var isRunning = false

    /// Points per second.
    static let speed: CGFloat = 45
    /// The rest at the start of each pass.
    static let pause: TimeInterval = 1.4
    /// Space between the end of the name and its next pass.
    static let gap: CGFloat = 56
    static let fadeWidth: CGFloat = 18

    private var scrolls: Bool {
        LiveTVSettings.shared.scrollingChannelNames && !reduceMotion && (isActive ?? isFocused)
            && fullWidth > boxWidth + 1 && boxWidth > 0
    }

    var body: some View {
        let wanted = scrolls
        let scrolls = wanted && isRunning
        Text(verbatim: text)
            .font(font)
            .lineLimit(1)
            .opacity(scrolls ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            // The whole name's width, measured without taking any space.
            .background(alignment: .leading) {
                Text(verbatim: text).font(font).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    TimelineView(.animation) { context in
                        HStack(spacing: Self.gap) {
                            Text(verbatim: text)
                            Text(verbatim: text)
                        }
                        .font(font)
                        .lineLimit(1)
                        .fixedSize()
                        .offset(x: Self.offset(at: context.date.timeIntervalSince(startedAt), width: fullWidth))
                    }
                    .frame(width: boxWidth, alignment: .leading)
                    .clipped()
                    .mask {
                        HStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: Self.fadeWidth)
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            .task(id: wanted) {
                isRunning = false
                guard wanted else { return }
                try? await Task.sleep(nanoseconds: UInt64(Self.pause * 1_000_000_000))
                guard !Task.isCancelled else { return }
                // The first pass has had its rest: it starts moving at once.
                startedAt = Date().addingTimeInterval(-Self.pause)
                isRunning = true
            }
    }

    /// Where the text sits `elapsed` seconds into scrolling: at rest for
    /// `pause`, then moving left until the second copy has reached the start,
    /// which looks the same as the first pass beginning again.
    nonisolated static func offset(at elapsed: TimeInterval, width: CGFloat) -> CGFloat {
        let travel = width + gap
        guard travel > 0 else { return 0 }
        let cycle = pause + Double(travel / speed)
        let t = elapsed.truncatingRemainder(dividingBy: cycle)
        return t < pause ? 0 : -CGFloat(t - pause) * speed
    }
}
#endif
