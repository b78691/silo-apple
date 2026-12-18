#if os(tvOS)
import SwiftUI

/// Live TV design tokens, from `LiveTV-Design/source/*.dc.html` and
/// `DESIGN_SPEC.md`. Values are points on the 1920×1080 tvOS grid
/// (1 design unit = 1 pt = 2 px on Apple TV 4K).
enum LiveTVTokens {
    // MARK: Colour

    enum Color {
        static let live = SwiftUI.Color(red: 1, green: 0x45 / 255, blue: 0x3A / 255)          // #FF453A
        static let success = SwiftUI.Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255) // #34C759
        static let activeText = SwiftUI.Color(red: 0x4A / 255, green: 0xDE / 255, blue: 0x80 / 255) // #4ADE80
        static let warning = SwiftUI.Color(red: 1, green: 0xD6 / 255, blue: 0x0A / 255)       // #FFD60A
        static let destructiveText = SwiftUI.Color(red: 1, green: 0x6B / 255, blue: 0x61 / 255) // #FF6B61
        /// Text on a white control (the player's controls over video).
        static let focusForeground = SwiftUI.Color(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255) // #0B0D12
        /// The bottom of the chosen background (fades into it).
        static var backgroundBottom: SwiftUI.Color { LiveTVTheme.shared.palette.bottom }

        static func white(_ opacity: Double) -> SwiftUI.Color { SwiftUI.Color.white.opacity(opacity) }
    }

    /// Guide and Settings background, in the chosen guide colours (Silo's
    /// own: linear 180°, #10232A → #0A161C (46%) → #070B10).
    static var backgroundGradient: LiveTVThemeBackground { LiveTVThemeBackground() }

    // MARK: Motion

    /// The design's `cubic-bezier(0.2, 0.8, 0.2, 1)` feel, as a spring with no
    /// bounce, used everywhere.
    ///
    /// It was that exact timing curve. A curve can't be retargeted: a
    /// press that lands mid-animation (a quick run across the guide, the
    /// sidebar called back as it leaves) starts a new curve at full speed
    /// on top of the old one, so motion lurched on every press. A spring
    /// carries its velocity into the new target, the way tvOS's own focus
    /// and scrolling move.
    static func ease(_ duration: Double) -> Animation {
        .smooth(duration: duration)
    }

    /// Focus lift and drop: a light spring, as tvOS moves focus itself.
    static let focusSpring = Animation.spring(response: 0.3, dampingFraction: 0.82)
    /// Content that changes in place (hero text, rows filling in).
    static let crossfade = Animation.smooth(duration: 0.24)

    /// How the guide's programme track moves as focus moves along it.
    enum ScrollPace: Equatable {
        /// One press at a time.
        case normal
        /// Presses in quick succession: shorter, so the track keeps up with
        /// the selector.
        case quick
        /// The sidebar is going or coming back in the same move: the track
        /// moves with the slide, or its programmes and its frame drift apart
        /// on two different animations.
        case layout
    }

    static func guideScroll(_ pace: ScrollPace) -> Animation {
        switch pace {
        // Long enough to glide rather than step. With a direction held, focus
        // moves about every 0.15 s and each press retargets the spring with
        // its speed, so the track runs smoothly behind the selector: a
        // critically damped spring trails a steady pace by duration / π of
        // it (0.24 s: about 135 pt at a half-hour cell per press), inside
        // the 176 pt look-ahead kept past the programme in focus.
        case .normal: ease(0.42)
        case .quick: ease(0.24)
        case .layout: ease(sidebarDuration)
        }
    }
    static let sidebarDuration = 0.45
    static let fadeDuration = 0.35
    static let glowDuration = 0.5

    // MARK: Focus

    enum Focus {
        static let cellScale: CGFloat = 1.045
        static let rowScale: CGFloat = 1.03
        static let shadowRadius: CGFloat = 24 // CSS blur 48 ≈ radius 24
        static let shadowY: CGFloat = 22
        static let shadowOpacity = 0.55
    }

    // MARK: Layout (guide)

    enum Guide {
        static let pageMargin: CGFloat = 88
        static let heroTop: CGFloat = 150
        static let heroHeight: CGFloat = 310
        static let heroGap: CGFloat = 64
        static let previewSize = CGSize(width: 540, height: 304)
        static let toolbarTop: CGFloat = 494
        static let toolbarHeight: CGFloat = 52
        static let gridTop: CGFloat = 572
        static let rulerHeight: CGFloat = 40
        static let rowsTopGap: CGFloat = 12
        static let channelColumnWidth: CGFloat = 280
        static let trackGap: CGFloat = 14
        static let rowHeight: CGFloat = 80
        static let rowGap: CGFloat = 8
        static let cellGap: CGFloat = 8
        static let cellRadius: CGFloat = 14
        /// 8.8 pt per minute: 30 minutes = 264 pt (was 9.6, a touch smaller so
        /// more of the evening and more channels fit).
        static let pointsPerMinute: CGFloat = 8.8
        static let sidebarWidth: CGFloat = 420
        static let sidebarGridLeft: CGFloat = 536
        static let categoryRowHeight: CGFloat = 62
        static let categoryRowGap: CGFloat = 6
        static let categoryRowRadius: CGFloat = 16
        static let rightFadeWidth: CGFloat = 180
        static let bottomFadeHeight: CGFloat = 120
        static let logoTile: CGFloat = 50
    }
}

extension Font {
    /// The system font (SF Pro) at a design size and weight. The mockups use
    /// Inter as a stand-in.
    static func liveTV(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

extension Color {
    /// `#RRGGBB` for channel tints in demo data.
    init(liveTVHex hex: String) {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
#endif
