#if os(tvOS)
import SwiftUI
import UIKit

/// Demo mode for screenshots: the real Silo top bar and the Live TV screens
/// on the design's fixed data and clock, with no network and no sign-in.
/// Started by `LiveTVDemoLoader.m` with `-LiveTVDemo`; `-LiveTVDemoState NN`
/// picks the design state (01, 02, …). Does nothing in Release builds.
@objc(LiveTVDemoLauncher)
final class LiveTVDemoLauncher: NSObject {
    @objc(installIn:)
    static func install(in window: UIWindow) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        var state = "01"
        if let index = arguments.firstIndex(of: "-LiveTVDemoState"), index + 1 < arguments.count {
            state = arguments[index + 1]
        }
        let host = UIHostingController(rootView: LiveTVDemoShell(state: state))
        host.view.backgroundColor = .black
        // Silo's own root may replace the root controller as it starts up;
        // put the demo back until it sticks.
        window.rootViewController = host
        for delay in [0.5, 1.5, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if window.rootViewController !== host { window.rootViewController = host }
            }
        }
        #endif
    }
}

#if DEBUG
/// The demo screen: Silo's top bar over a Live TV state.
struct LiveTVDemoShell: View {
    let state: String
    @State private var model = LiveTVGuideModel(source: LiveTVDemoSource(), clock: { LiveTVDemoSource.now })
    @State private var ready = false

    var body: some View {
        ZStack(alignment: .top) {
            LiveTVGuideView(model: model)
                .opacity(ready ? 1 : 0)
            TVTopMenuBar(
                roots: [.home, .libraryType(.movies), .libraryType(.series), .liveTV, .recommendations, .calendar],
                selectedRoot: .liveTV,
                currentProfile: nil,
                isMenuFocused: .constant(false),
                focusedPanelElement: .constant(nil),
                isFocusSuppressed: true,
                focusRequest: 0,
                openPanel: nil,
                panelHasFocus: false,
                panelEntersFocus: false,
                onSelectRoot: { _ in },
                onSearch: {},
                onDwell: { _ in },
                onEnterPanel: { _ in },
                onEnterContent: {},
                onProfilePressed: {},
                onContentFocusHandoff: {}
            )
        }
        .ignoresSafeArea()
        .task {
            await model.load(preferredCategoryID: "uk-ent")
            ready = true
            try? await Task.sleep(nanoseconds: 300_000_000)
            switch state {
            case "02":
                // Grid mode, focus on Good Morning Britain (ITV1).
                if let itv = model.channels.first(where: { $0.number == 102 }),
                   let live = model.liveProgramme(on: itv) {
                    model.requestFocus(.cell(LiveTVGuideCellID(streamID: itv.streamID, start: live.start)))
                }
            default:
                // Sidebar mode, focus on UK | Entertainment.
                model.requestFocus(.category("uk-ent"))
            }
        }
    }
}
#endif
#endif
