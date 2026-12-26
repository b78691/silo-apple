#if os(tvOS)
import SwiftUI

/// What the `// LIVETV-HOOK` lines in `tvOS/Navigation/` call into. Kept
/// here so each hook stays a single line.
enum LiveTVTab {
    /// Roots the bar inserts after the library tabs and before For You.
    static var roots: [TVRootDestination] { [.iptv] }
}

extension Array where Element == TVRootDestination {
    /// `.iptv` is this fork's tab; `.liveTV` is Silo's own (its "Live" tab, shown
    /// after Calendar when the Silo server offers channels).
    /// The bar's roots with Live TV after the library tabs (between Series
    /// and For You in the usual bar).
    var withLiveTV: [TVRootDestination] {
        guard !contains(.iptv) else { return self }
        var roots = self
        let index = roots.firstIndex(of: .recommendations) ?? roots.firstIndex(of: .calendar) ?? roots.endIndex
        roots.insert(contentsOf: LiveTVTab.roots, at: index)
        return roots
    }
}

extension LiveTVText {
    static var tabResource: LocalizedStringResource { resource("livetv.tab", "Live TV") }
}

/// Whether a live picture is playing: the guide's preview tile, or the
/// full-screen player.
@MainActor
@Observable
final class IPTVOnAir {
    static let shared = IPTVOnAir()
    var previewPlaying = false
    var playerOpen = false
    var isLive: Bool { previewPlaying || playerOpen }
}

/// The small red live dot before "Live TV" in the top bar (10 pt, 10 pt
/// gap), shown only while a live picture is playing (the guide's preview,
/// or the player), so it means "on air" rather than being decoration.
struct LiveTVTabDot: ViewModifier {
    let root: TVRootDestination
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if root == .iptv {
            let live = IPTVOnAir.shared.isLive
            HStack(spacing: live ? 10 : 0) {
                Circle()
                    .fill(LiveTVTokens.Color.live)
                    .frame(width: live ? 10 : 0, height: 10)
                    .opacity(live ? 1 : 0)
                content
            }
            .animation(reduceMotion ? nil : LiveTVTokens.ease(0.3), value: live)
        } else {
            content
        }
    }
}
#endif
