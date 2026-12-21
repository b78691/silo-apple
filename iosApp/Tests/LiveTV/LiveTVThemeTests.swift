#if os(tvOS)
import XCTest
@testable import Silo

/// Guide colours (Settings › Display) and the player's connections panel.
final class LiveTVThemeTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
    }

    private func makeSettings() -> LiveTVSettings {
        let name = "org.silo.livetv.test.\(UUID().uuidString)"
        suites.append(name)
        return LiveTVSettings(defaults: UserDefaults(suiteName: name)!)
    }

    func testDefaultsAreSilosOwnLook() {
        let theme = LiveTVTheme(settings: makeSettings())
        XCTAssertEqual(theme.background, .silo)
        XCTAssertEqual(theme.selection, .white)
        XCTAssertEqual(theme.genreColours, .bar)
    }

    func testChoicesAreSavedUnderLiveTVKeys() {
        let settings = makeSettings()
        let theme = LiveTVTheme(settings: settings)
        theme.background = .midnight
        theme.selection = .ember
        theme.genreColours = .tint
        // A new launch reads them back.
        let again = LiveTVTheme(settings: settings)
        XCTAssertEqual(again.background, .midnight)
        XCTAssertEqual(again.selection, .ember)
        XCTAssertEqual(again.genreColours, .tint)
        // Every key is a `livetv.` key, so the Keychain backup copies it.
        let keys = settings.defaults.dictionaryRepresentation().keys
        for key in ["livetv.guideBackground", "livetv.guideSelection", "livetv.genreColours"] {
            XCTAssertTrue(keys.contains(key), key)
        }
        theme.reset()
        XCTAssertEqual(LiveTVTheme(settings: settings).background, .silo)
    }

    /// Lowest delay by default: the raw stream, the fast join, no extra
    /// cushion, the normal buffer. A choice the user made is kept.
    func testDefaultsFavourTheLowestDelay() {
        let settings = makeSettings()
        XCTAssertEqual(settings.streamFormat, .mpegTS)
        XCTAssertEqual(settings.networkBufferSeconds, 0)
        XCTAssertFalse(settings.largeBuffer)
        settings.streamFormat = .hls
        XCTAssertEqual(settings.streamFormat, .hls)
    }

    /// Buffer size: Normal by default, Zero is kept, and a setup saved before
    /// Zero existed keeps its Large choice.
    func testBufferSizeChoicesAndOlderSaves() {
        let settings = makeSettings()
        XCTAssertEqual(settings.bufferSize, .normal)
        settings.bufferSize = .zero
        XCTAssertEqual(settings.bufferSize, .zero)
        XCTAssertFalse(settings.largeBuffer)

        let older = makeSettings()
        older.defaults.set(true, forKey: "livetv.largeBuffer")
        XCTAssertEqual(older.bufferSize, .large)
        older.largeBuffer = false
        XCTAssertEqual(older.bufferSize, .normal)
    }

    func testAnUnknownSavedValueFallsBackToDefault() {
        let settings = makeSettings()
        settings.defaults.set("sparkles", forKey: "livetv.guideBackground")
        XCTAssertEqual(settings.guideBackground, .silo)
    }

    func testPresetsAreTheTwentyEightDesignedPairings() {
        let presets = LiveTVThemePreset.all
        XCTAssertEqual(presets.count, 28)
        XCTAssertEqual(Set(presets.map(\.id)).count, 28)
        // Each new background comes with its own selection, named after the background.
        XCTAssertEqual(LiveTVThemePreset.matching(.cinema, .champagne)?.name, LiveTVTheme.Background.cinema.name)
        XCTAssertEqual(LiveTVThemePreset.matching(.neonCity, .electric)?.name, LiveTVTheme.Background.neonCity.name)
        XCTAssertEqual(LiveTVThemePreset.matching(.ember, .ember)?.name, LiveTVTheme.Background.ember.name)
        XCTAssertEqual(LiveTVThemePreset.matching(.midnight, .ember)?.name, "Midnight + Ember gradient")
        // A mix that isn't a preset still gets a label.
        XCTAssertNil(LiveTVThemePreset.matching(.plum, .gold))
        XCTAssertEqual(LiveTVThemePreset.label(.plum, .gold), "Plum + Gold gradient")
    }

    func testGenreColoursDrawBarsOrTintsNotBoth() {
        let theme = LiveTVTheme(settings: nil)
        theme.genreColours = .bar
        XCTAssertNotNil(theme.genreBar(.sports))
        XCTAssertNil(theme.genreFill(.sports, status: .live))
        theme.genreColours = .tint
        XCTAssertNil(theme.genreBar(.sports))
        XCTAssertNotNil(theme.genreFill(.sports, status: .live))
        // A programme with no genre keeps the background's fill.
        XCTAssertNil(theme.genreFill(.none, status: .live))
        theme.genreColours = .off
        XCTAssertNil(theme.genreBar(.sports))
        XCTAssertNil(theme.genreFill(.sports, status: .live))
    }

    func testEveryColouredSelectionHasAGradientOrColourAndDarkText() {
        for selection in LiveTVTheme.Selection.allCases {
            XCTAssertFalse(selection.colors.isEmpty, selection.rawValue)
            XCTAssertLessThanOrEqual(selection.colors.count, 2, selection.rawValue)
        }
        XCTAssertEqual(LiveTVTheme.Background.allCases.count, 24)
        XCTAssertEqual(LiveTVTheme.Selection.allCases.count, 20)
    }

    // MARK: Connections panel

    private func entry(_ id: String, active: Int?, max: Int?, here: Int) -> LiveConnectionsMonitor.Entry {
        LiveConnectionsMonitor.Entry(id: id, name: id, active: active, max: max, here: here)
    }

    func testThePlayingProviderComesFirst() {
        let ordered = LiveConnectionsMonitor.ordered(
            [entry("a", active: 1, max: 5, here: 0), entry("b", active: 2, max: 5, here: 1)], playing: "b")
        XCTAssertEqual(ordered.map(\.id), ["b", "a"])
    }

    func testInUseNeverShowsFewerThanThisAppleTVHolds() {
        // The provider hasn't counted the stream that just opened.
        XCTAssertEqual(LiveConnectionsMonitor.inUse(entry("a", active: 0, max: 5, here: 1)), 1)
        XCTAssertEqual(LiveConnectionsMonitor.inUse(entry("a", active: 3, max: 5, here: 1)), 3)
        XCTAssertEqual(LiveConnectionsMonitor.inUse(entry("a", active: nil, max: nil, here: 2)), 2)
        // Of 5 counted with 1 open here, the 3 closed here lately are clearing.
        XCTAssertEqual(LiveConnectionsMonitor.clearing(active: 5, here: 1, closed: 3), 3)
        XCTAssertEqual(LiveConnectionsMonitor.clearing(active: 2, here: 1, closed: 3), 1, "two have gone already")
        XCTAssertEqual(LiveConnectionsMonitor.clearing(active: 1, here: 1, closed: 3), 0)
        XCTAssertEqual(LiveConnectionsMonitor.clearing(active: nil, here: 1, closed: 3), 0)
    }

    @MainActor
    func testSummaryText() {
        XCTAssertEqual(LiveConnectionsStatusView.summary(entry("a", active: 2, max: 5, here: 1)), "2 of 5 in use · 1 here")
        XCTAssertEqual(LiveConnectionsStatusView.summary(entry("a", active: nil, max: nil, here: 1)), "1 here")
    }
}
#endif
