#if os(tvOS)
import SwiftUI

/// What the `// LIVETV-HOOK` lines in `tvOS/Navigation/` call into. Kept
/// here so each hook stays a single line.
enum LiveTVTab {
    /// Roots the bar inserts after the library tabs and before For You.
    static var roots: [TVRootDestination] { [.liveTV] }
}

extension Array where Element == TVRootDestination {
    /// The bar's roots with Live TV after the library tabs (between Series
    /// and For You in the usual bar).
    var withLiveTV: [TVRootDestination] {
        guard !contains(.liveTV) else { return self }
        var roots = self
        let index = roots.firstIndex(of: .recommendations) ?? roots.firstIndex(of: .calendar) ?? roots.endIndex
        roots.insert(contentsOf: LiveTVTab.roots, at: index)
        return roots
    }
}

extension LiveTVText {
    static var tabResource: LocalizedStringResource { resource("livetv.tab", "Live TV") }
}

/// The small red live dot before "Live TV" in the top bar (10 pt, 10 pt gap).
struct LiveTVTabDot: ViewModifier {
    let root: TVRootDestination

    func body(content: Content) -> some View {
        if root == .liveTV {
            HStack(spacing: 10) {
                Circle()
                    .fill(LiveTVTokens.Color.live)
                    .frame(width: 10, height: 10)
                content
            }
        } else {
            content
        }
    }
}
#endif
