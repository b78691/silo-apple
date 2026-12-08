#if os(tvOS)
import SwiftUI

/// The Live TV focus look: unfocused it draws `background` with `foreground`
/// text; focused it turns white with near-black text, scales up and lifts on
/// a soft shadow. Draws its own focus, so the system effect is off.
struct LiveTVFocusStyle: ButtonStyle {
    var background: Color = LiveTVTokens.Color.white(0.07)
    var foreground: Color = LiveTVTokens.Color.white(0.78)
    var focusedScale: CGFloat = LiveTVTokens.Focus.rowScale
    var cornerRadius: CGFloat? = nil
    /// Shadow for the focused state (CSS `0 22 48 rgba(0,0,0,.55)`).
    var shadowY: CGFloat = LiveTVTokens.Focus.shadowY
    var shadowRadius: CGFloat = LiveTVTokens.Focus.shadowRadius
    var shadowOpacity: Double = LiveTVTokens.Focus.shadowOpacity

    func makeBody(configuration: Configuration) -> some View {
        StyledBody(configuration: configuration, style: self)
    }

    struct StyledBody: View {
        let configuration: ButtonStyleConfiguration
        let style: LiveTVFocusStyle
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .foregroundStyle(isFocused ? LiveTVTokens.Color.focusForeground : style.foreground)
                .background {
                    shape.liveTVFocusFill(isFocused ? LiveTVTokens.Color.focusBackground : style.background,
                                          focused: isFocused, shadowOpacity: style.shadowOpacity,
                                          radius: style.shadowRadius, y: style.shadowY)
                }
                .scaleEffect(isFocused ? style.focusedScale : (configuration.isPressed ? 0.98 : 1))
                .zIndex(isFocused ? 4 : 0)
                .animation(reduceMotion ? nil : LiveTVTokens.ease(LiveTVTokens.focusDuration), value: isFocused)
        }

        private var shape: some Shape {
            RoundedRectangle(cornerRadius: style.cornerRadius ?? 1000, style: .continuous)
        }
    }
}

/// A pill button label: optional leading icon, text, design height.
struct LiveTVPillLabel: View {
    var systemImage: String?
    var title: String
    var height: CGFloat = 52
    var font: Font = .liveTV(21, .medium)
    var horizontalPadding: CGFloat = 26
    var iconSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 10) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize * 0.9, weight: .semibold))
                    .frame(width: iconSize, height: iconSize)
            }
            Text(title).font(font).lineLimit(1)
        }
        .padding(.horizontal, horizontalPadding)
        .frame(height: height)
    }
}

/// `LIVE` / `UP NEXT` / `CATCH-UP` status pill.
struct LiveTVStatusPill: View {
    enum Kind { case live, upNext, catchUp }
    var kind: Kind
    var height: CGFloat = 32
    var fontSize: CGFloat = 16
    var dotSize: CGFloat = 8

    var body: some View {
        HStack(spacing: 8) {
            if kind == .live {
                Circle().fill(.white).frame(width: dotSize, height: dotSize)
            }
            Text(text)
                .font(.liveTV(fontSize, .bold))
                .tracking(1.6)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(kind == .live ? LiveTVTokens.Color.live : LiveTVTokens.Color.white(0.16))
        )
    }

    private var text: String {
        switch kind {
        case .live: return LiveTVText.live
        case .upNext: return LiveTVText.upNext
        case .catchUp: return LiveTVText.catchUp
        }
    }
}

/// Outlined format badge (`1080P`, `AAC STEREO`).
struct LiveTVOutlineBadge: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.liveTV(15, .semibold))
            .tracking(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(LiveTVTokens.Color.white(0.4), lineWidth: 1.5)
            )
    }
}

/// Small filled badge in a channel cell (`HD`, `CATCH-UP`).
struct LiveTVChannelBadge: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.liveTV(12, .bold))
            .tracking(1)
            .foregroundStyle(LiveTVTokens.Color.white(0.8))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LiveTVTokens.Color.white(0.14)))
    }
}

/// A thin rounded progress bar.
struct LiveTVProgressBar: View {
    var fraction: Double
    var height: CGFloat = 4
    var track: Color = LiveTVTokens.Color.white(0.18)
    var fill: Color = .white

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill)
                    .frame(width: proxy.size.width * CGFloat(min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

/// A round icon button label (64 pt).
struct LiveTVRoundIcon: View {
    var systemImage: String
    var size: CGFloat = 64
    var iconSize: CGFloat = 26

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: iconSize * 0.85, weight: .semibold))
            .frame(width: size, height: size)
    }
}

extension Shape {
    /// A focusable control's background: the fill, casting the focus shadow
    /// only while focused. The shadow belongs to this one shape rather than
    /// the whole label, so an unfocused row (most of the screen) costs no
    /// shadow pass at all, and a focused one shadows a single shape.
    func liveTVFocusFill(_ color: Color, focused: Bool, shadowOpacity: Double, radius: CGFloat, y: CGFloat) -> some View {
        fill(color).shadow(color: .black.opacity(focused ? shadowOpacity : 0),
                           radius: focused ? radius : 0, y: focused ? y : 0)
    }
}
#endif
