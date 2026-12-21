#if os(tvOS)
import SwiftUI

/// The Live TV focus look: unfocused it draws `background` with `foreground`
/// text; focused it takes the chosen selection (white with near-black text
/// by default), scales up and lifts on a soft shadow. Draws its own focus,
/// so the system effect is off.
struct LiveTVFocusStyle: ButtonStyle {
    /// nil: a 7% fill in the background's tint.
    var background: Color? = nil
    var foreground: Color = LiveTVTokens.Color.white(0.78)
    var focusedScale: CGFloat = LiveTVTokens.Focus.rowScale
    var cornerRadius: CGFloat? = nil
    /// Shadow for the focused state (CSS `0 22 48 rgba(0,0,0,.55)`).
    var shadowY: CGFloat = LiveTVTokens.Focus.shadowY
    var shadowRadius: CGFloat = LiveTVTokens.Focus.shadowRadius
    var shadowOpacity: Double = LiveTVTokens.Focus.shadowOpacity
    /// False over video (the player, Multiview): white focus, untinted.
    var themed = true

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
                .foregroundStyle(isFocused ? focusedText : style.foreground)
                .background {
                    if style.themed {
                        shape.liveTVSelectionFill(style.background ?? LiveTVTheme.shared.surface(0.07), focused: isFocused,
                                                  shadowOpacity: style.shadowOpacity,
                                                  radius: style.shadowRadius, y: style.shadowY)
                    } else {
                        shape.liveTVFocusFill(isFocused ? Color.white : (style.background ?? LiveTVTokens.Color.white(0.07)),
                                              focused: isFocused, shadowOpacity: style.shadowOpacity,
                                              radius: style.shadowRadius, y: style.shadowY)
                    }
                }
                .scaleEffect(isFocused ? style.focusedScale : (configuration.isPressed ? 0.98 : 1))
                .zIndex(isFocused ? 4 : 0)
                .animation(reduceMotion ? nil : LiveTVTokens.focusSpring, value: isFocused)
        }

        private var shape: some Shape {
            RoundedRectangle(cornerRadius: style.cornerRadius ?? 1000, style: .continuous)
        }

        private var focusedText: Color {
            style.themed ? .liveTVSelectionText : LiveTVTokens.Color.focusForeground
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

/// The guide's `LIVE` and `NEW` programme badges: LIVE filled in the live
/// red (reads on any cell, focused or not), NEW outlined in the text colour
/// so it follows the cell into the selection's colours.
struct LiveTVProgrammeBadges: View {
    var flags: LiveTVProgrammeFlags
    /// Leave out LIVE (the hero's status pill already says LIVE).
    var hidesLive = false
    /// Kept small so a badge sits under the title rather than competing with
    /// it; 10 pt is still readable from the sofa (9 pt was not).
    var fontSize: CGFloat = 10
    var height: CGFloat = 16
    var spacing: CGFloat = 5

    var body: some View {
        HStack(spacing: spacing) {
            if flags.contains(.live), !hidesLive {
                Text(LiveTVText.liveBadge)
                    .font(.liveTV(fontSize, .bold))
                    .tracking(fontSize * 0.08)
                    .foregroundStyle(.white)
                    .padding(.horizontal, fontSize * 0.55)
                    .frame(height: height)
                    .background(RoundedRectangle(cornerRadius: height * 0.25, style: .continuous)
                        .fill(LiveTVTokens.Color.live))
            }
            if flags.contains(.new) {
                Text(LiveTVText.newBadge)
                    .font(.liveTV(fontSize, .bold))
                    .tracking(fontSize * 0.08)
                    .padding(.horizontal, fontSize * 0.55)
                    .frame(height: height)
                    .overlay(RoundedRectangle(cornerRadius: height * 0.25, style: .continuous)
                        .strokeBorder(lineWidth: 1.5)
                        .opacity(0.7))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.spoken(flags, hidesLive: hidesLive)))
    }

    /// "Live, New" for VoiceOver and cell labels.
    static func spoken(_ flags: LiveTVProgrammeFlags, hidesLive: Bool = false) -> String {
        var words: [String] = []
        if flags.contains(.live), !hidesLive { words.append(LiveTVText.string("livetv.badge.liveSpoken", "Live")) }
        if flags.contains(.new) { words.append(LiveTVText.string("livetv.badge.newSpoken", "New")) }
        return words.joined(separator: ", ")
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

/// The catch-up mark on a channel's logo: a clock turning back, on a small
/// dark disc so it reads over any logo.
struct LiveTVCatchUpClock: View {
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: "clock.arrow.circlepath")
            .font(.system(size: size * 0.58, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.92)))
            .overlay(Circle().strokeBorder(LiveTVTokens.Color.white(0.35), lineWidth: 1.5))
            .accessibilityLabel(Text(LiveTVText.catchUpBadge))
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
    func liveTVFocusFill<S: ShapeStyle>(_ color: S, focused: Bool, shadowOpacity: Double, radius: CGFloat, y: CGFloat,
                                        shadow: Color = .black) -> some View {
        fill(color).shadow(color: shadow.opacity(focused ? shadowOpacity : 0),
                           radius: focused ? radius : 0, y: focused ? y : 0)
    }

    /// A control's background in the chosen selection (Settings › Guide
    /// colours): `unfocused`, and while focused the selection over it, lifted
    /// on its shadow (a soft glow for a coloured one).
    ///
    /// The selection fades in and out as a layer of its own. As one fill that
    /// changed colour, a gradient selection (most of them) couldn't blend from
    /// the plain fill and snapped, and the shadow's blur was worked out again
    /// on every frame as its radius grew. Nothing of it exists while the
    /// control isn't focused.
    func liveTVSelectionFill(_ unfocused: Color, focused: Bool, shadowOpacity: Double, radius: CGFloat,
                             y: CGFloat) -> some View {
        let selection = LiveTVTheme.shared.selection
        let coloured = selection != .white
        return fill(unfocused).overlay {
            if focused {
                fill(selection.fill)
                    .shadow(color: selection.shadow.opacity(coloured ? 0.5 : shadowOpacity), radius: radius,
                            y: coloured ? y * 0.5 : y)
                    .transition(.opacity)
            }
        }
    }
}

extension Color {
    /// Text on a focused control in the chosen selection.
    static var liveTVSelectionText: Color { LiveTVTheme.shared.selection.text }
}
#endif
