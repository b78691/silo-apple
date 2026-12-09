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
        static let focusBackground = SwiftUI.Color.white
        static let focusForeground = SwiftUI.Color(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255) // #0B0D12
        static let backgroundTop = SwiftUI.Color(red: 0x10 / 255, green: 0x23 / 255, blue: 0x2A / 255) // #10232A
        static let backgroundMid = SwiftUI.Color(red: 0x0A / 255, green: 0x16 / 255, blue: 0x1C / 255) // #0A161C
        static let backgroundBottom = SwiftUI.Color(red: 0x07 / 255, green: 0x0B / 255, blue: 0x10 / 255) // #070B10

        static func white(_ opacity: Double) -> SwiftUI.Color { SwiftUI.Color.white.opacity(opacity) }
    }

    /// Guide and Settings background: linear 180°, #10232A → #0A161C (46%) → #070B10.
    static var backgroundGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.backgroundTop, location: 0),
                .init(color: Color.backgroundMid, location: 0.46),
                .init(color: Color.backgroundBottom, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    // MARK: Motion

    /// `cubic-bezier(0.2, 0.8, 0.2, 1)`, used everywhere.
    static func ease(_ duration: Double) -> Animation {
        .timingCurve(0.2, 0.8, 0.2, 1, duration: duration)
    }

    static let focusDuration = 0.32
    /// Focus lift and drop: a light spring, as tvOS moves focus itself.
    static let focusSpring = Animation.spring(response: 0.32, dampingFraction: 0.84)
    /// Content that changes in place (hero text, rows filling in).
    static let crossfade = Animation.easeOut(duration: 0.22)
    static let sidebarDuration = 0.5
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
        static let channelColumnWidth: CGFloat = 300
        static let trackGap: CGFloat = 14
        static let rowHeight: CGFloat = 88
        static let rowGap: CGFloat = 10
        static let cellGap: CGFloat = 8
        static let cellRadius: CGFloat = 14
        /// 9.6 pt per minute: 30 minutes = 288 pt.
        static let pointsPerMinute: CGFloat = 9.6
        static let sidebarWidth: CGFloat = 420
        static let sidebarGridLeft: CGFloat = 536
        static let categoryRowHeight: CGFloat = 62
        static let categoryRowGap: CGFloat = 6
        static let categoryRowRadius: CGFloat = 16
        static let rightFadeWidth: CGFloat = 180
        static let bottomFadeHeight: CGFloat = 120
        static let logoTile: CGFloat = 56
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
