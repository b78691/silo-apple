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
        if ["03", "04", "05", "19", "20"].contains(state) {
            LiveTVDemoPlayer(state: state)
        } else if ["11", "12", "13", "14", "15", "16", "17", "18"].contains(state) {
            LiveTVDemoSports(state: state)
        } else if state == "21" {
            LiveTVDemoSearch()
        } else if let section = Self.settingsSection(state) {
            ZStack(alignment: .top) {
                LiveTVDemoSettings(section: section)
                bar
            }
            .ignoresSafeArea()
        } else {
            guide
        }
    }

    static func settingsSection(_ state: String) -> LiveTVSettingsModel.Section? {
        switch state {
        case "06": return .accounts
        case "07": return .guide
        case "08": return .channels
        case "09": return .playback
        case "10": return .parental
        default: return nil
        }
    }


    private var bar: some View {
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

    private var guide: some View {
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

/// Settings states 06–10 on the design's account.
struct LiveTVDemoSettings: View {
    let section: LiveTVSettingsModel.Section
    @State private var model = LiveTVSettingsModel(demo: true)

    var body: some View {
        LiveTVSettingsView(model: model, onBack: {})
            .onAppear { model.section = section }
    }
}

/// State 21: guide search with "news" typed.
struct LiveTVDemoSearch: View {
    var body: some View {
        LiveTVSearchView(source: LiveTVDemoSource(), onPlay: { _, _, _ in }, onClose: {}, initialQuery: "news")
            .ignoresSafeArea()
    }
}

/// Player states 03 (at the live edge), 04 (40 minutes behind) and 05
/// (stats HUD) on the design's data: BBC One, Breakfast 06:00–09:15, 07:20.
struct LiveTVDemoPlayer: View {
    let state: String
    @State private var model: LivePlayerModel?

    /// 06:00 + 1:20:14, the design's playhead.
    private static let now = LiveTVDemoSource.base.addingTimeInterval(-3600 + 80 * 60 + 14)

    var body: some View {
        Group {
            if let model {
                // 19: the audio tracks panel; 20: the Playback Menu.
                LivePlayerView(model: model, demoOverlay: state == "19" ? .audio : (state == "20" ? .menu : nil), onClose: {})
            } else {
                Color.black
            }
        }
        .ignoresSafeArea()
        .task {
            let source = LiveTVDemoSource()
            let all = await source.channels(in: LiveTVGuideCategory(kind: .all, name: "", count: 0, isLocked: false))
            guard let bbc = all.first(where: { $0.number == 101 }) else { return }
            let listings = await source.programmes(for: [bbc], from: .distantPast, to: .distantFuture)[bbc.guideKey] ?? []
            let player = LivePlayerModel(
                request: LiveTVPlaybackRequest(channel: bbc, lineup: all, mode: .live),
                engine: nil, guide: source, clock: { Self.now }
            )
            player.setDemoState(behind: state == "04" ? 40 * 60 : 0, programme: listings.first,
                                upNext: listings.dropFirst().first, samples: Self.series())
            if state == "05" {
                player.controlsVisible = false
                player.statsVisible = true
            }
            model = player
        }
    }

    /// The bitrate series from StatsHUD.dc.html.
    static func series() -> [Double] {
        var v = 6.4
        var out: [Double] = []
        for i in 0..<60 {
            let d = Double(i)
            v = min(9.2, max(3.9, v + sin(d * 0.7) * 0.9 + cos(d * 1.9) * 0.5 + (6.4 - v) * 0.2))
            out.append(v)
        }
        return out
    }
}
#endif
#endif
