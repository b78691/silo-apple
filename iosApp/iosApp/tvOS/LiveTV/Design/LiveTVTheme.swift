#if os(tvOS)
import Observation
import SwiftUI

/// Guide colours (Settings › Display): the background, the selection (the
/// focused cell or row) and how genres show on programme cells, chosen
/// separately so any background goes with any selection.
///
/// Live TV's screens read it while drawing, so a change shows at once. Full-
/// screen video and the player's controls over it keep their own colours;
/// Multiview's white outline stays white.
@Observable
final class LiveTVTheme: @unchecked Sendable {
    static let shared = LiveTVTheme(settings: .shared)

    var background: Background { didSet { settings?.guideBackground = background } }
    var selection: Selection { didSet { settings?.guideSelection = selection } }
    var genreColours: GenreColours { didSet { settings?.genreColours = genreColours } }

    private let settings: LiveTVSettings?

    init(settings: LiveTVSettings?) {
        self.settings = settings
        background = settings?.guideBackground ?? .silo
        selection = settings?.guideSelection ?? .white
        genreColours = settings?.genreColours ?? .bar
    }

    /// Reads the colours again after a phone restore rewrote the suite.
    func reloadFromDefaults() {
        guard let settings else { return }
        background = settings.guideBackground
        selection = settings.guideSelection
        genreColours = settings.genreColours
    }

    /// Back to Silo's own look.
    func reset() {
        background = .silo
        selection = .white
        genreColours = .bar
    }

    // MARK: Background

    enum Background: String, CaseIterable, Sendable {
        case silo, graphite, midnight, plum, pitch, oled
        case aurora, ember, synthwave, ocean, gold, rose

        struct Palette {
            /// The 180° gradient: top, middle (at 46%), bottom.
            var top: Color, mid: Color, bottom: Color
            /// A soft glow over the gradient, if the background has one.
            var glow: Color? = nil
            var glowCenter: UnitPoint = .top
            /// Light tint for cells, rows and channel tiles (white for the
            /// neutral backgrounds).
            var surface: Color = .white
        }

        var palette: Palette {
            switch self {
            case .silo: return Palette(top: hex("#10232A"), mid: hex("#0A161C"), bottom: hex("#070B10"))
            case .graphite: return Palette(top: hex("#1F1F22"), mid: hex("#131315"), bottom: hex("#060606"))
            case .midnight: return Palette(top: hex("#16245A"), mid: hex("#0B1433"), bottom: hex("#04060E"),
                                           surface: rgb(190, 205, 255))
            case .plum: return Palette(top: hex("#33173F"), mid: hex("#1A0C22"), bottom: hex("#08040B"),
                                       surface: rgb(235, 200, 255))
            case .pitch: return Palette(top: hex("#0F3322"), mid: hex("#0A1D14"), bottom: hex("#040A07"),
                                        surface: rgb(200, 255, 220))
            case .oled: return Palette(top: .black, mid: .black, bottom: .black)
            case .aurora: return Palette(top: hex("#0A2A3A"), mid: hex("#151036"), bottom: hex("#05050E"),
                                         glow: hex("#5EEAD4"), glowCenter: UnitPoint(x: 0.85, y: 0),
                                         surface: rgb(200, 230, 255))
            case .ember: return Palette(top: hex("#3A1610"), mid: hex("#1B0A08"), bottom: hex("#070303"),
                                        glow: hex("#FF783C"), glowCenter: UnitPoint(x: 0.1, y: 0),
                                        surface: rgb(255, 220, 200))
            case .synthwave: return Palette(top: hex("#24093D"), mid: hex("#120526"), bottom: hex("#050209"),
                                            glow: hex("#FF4FD8"), glowCenter: UnitPoint(x: 0.5, y: 1.1),
                                            surface: rgb(240, 200, 255))
            case .ocean: return Palette(top: hex("#063443"), mid: hex("#041A24"), bottom: hex("#02080C"),
                                        surface: rgb(190, 240, 255))
            case .gold: return Palette(top: hex("#2A2210"), mid: hex("#141008"), bottom: hex("#060504"),
                                       surface: rgb(255, 240, 200))
            case .rose: return Palette(top: hex("#36122A"), mid: hex("#1A0814"), bottom: hex("#070306"),
                                       surface: rgb(255, 210, 230))
            }
        }

        var name: String {
            switch self {
            case .silo: return LiveTVText.string("livetv.theme.silo", "Silo")
            case .graphite: return LiveTVText.string("livetv.theme.graphite", "Graphite")
            case .midnight: return LiveTVText.string("livetv.theme.midnight", "Midnight")
            case .plum: return LiveTVText.string("livetv.theme.plum", "Plum")
            case .pitch: return LiveTVText.string("livetv.theme.pitch", "Pitch")
            case .oled: return LiveTVText.string("livetv.theme.oled", "OLED Black")
            case .aurora: return LiveTVText.string("livetv.theme.aurora", "Aurora")
            case .ember: return LiveTVText.string("livetv.theme.ember", "Ember")
            case .synthwave: return LiveTVText.string("livetv.theme.synthwave", "Synthwave")
            case .ocean: return LiveTVText.string("livetv.theme.ocean", "Deep Ocean")
            case .gold: return LiveTVText.string("livetv.theme.gold", "Gold")
            case .rose: return LiveTVText.string("livetv.theme.rose", "Rosé")
            }
        }

        /// The selection that comes with this background in the designs.
        var matchingSelection: Selection {
            switch self {
            case .aurora: return .aurora
            case .ember: return .ember
            case .synthwave: return .neon
            case .ocean: return .sky
            case .gold: return .gold
            case .rose: return .rose
            default: return .white
            }
        }
    }

    // MARK: Selection

    enum Selection: String, CaseIterable, Sendable {
        case white, aurora, ember, neon, sky, gold, rose, mint

        /// One colour, or the two ends of a 100° gradient.
        var colors: [Color] {
            switch self {
            case .white: return [.white]
            case .aurora: return [hex("#5EEAD4"), hex("#818CF8")]
            case .ember: return [hex("#FFC170"), hex("#FF6B6B")]
            case .neon: return [hex("#FF6BE0"), hex("#5BC8FF")]
            case .sky: return [hex("#8BDCFF")]
            case .gold: return [hex("#FDE68A"), hex("#F5A70B")]
            case .rose: return [hex("#FBD3E9"), hex("#F472B6")]
            case .mint: return [hex("#7CF2B0")]
            }
        }

        /// Dark text, picked per colour so titles read from the sofa.
        var text: Color {
            switch self {
            case .white: return hex("#0B0D12")
            case .aurora: return hex("#081226")
            case .ember: return hex("#2A0805")
            case .neon: return hex("#16041F")
            case .sky: return hex("#04202C")
            case .gold: return hex("#2A1C02")
            case .rose: return hex("#2E0619")
            case .mint: return hex("#04210F")
            }
        }

        /// The lift under a focused control: black for white, the colour
        /// itself (a soft glow) otherwise.
        var shadow: Color {
            switch self {
            case .white: return .black
            case .aurora: return hex("#818CF8")
            case .ember: return hex("#FF6B6B")
            case .neon: return hex("#FF4FD8")
            case .sky: return hex("#8BDCFF")
            case .gold: return hex("#F5A70B")
            case .rose: return hex("#F472B6")
            case .mint: return hex("#7CF2B0")
            }
        }

        var fill: AnyShapeStyle {
            let colors = colors
            if colors.count == 1 { return AnyShapeStyle(colors[0]) }
            // 100° in CSS: left to right, slightly downwards.
            return AnyShapeStyle(LinearGradient(colors: colors, startPoint: UnitPoint(x: 0, y: 0.41),
                                                 endPoint: UnitPoint(x: 1, y: 0.59)))
        }

        var name: String {
            switch self {
            case .white: return LiveTVText.string("livetv.theme.white", "White")
            case .aurora: return LiveTVText.string("livetv.theme.auroraGradient", "Aurora gradient")
            case .ember: return LiveTVText.string("livetv.theme.emberGradient", "Ember gradient")
            case .neon: return LiveTVText.string("livetv.theme.neonGradient", "Neon gradient")
            case .sky: return LiveTVText.string("livetv.theme.sky", "Sky")
            case .gold: return LiveTVText.string("livetv.theme.goldGradient", "Gold gradient")
            case .rose: return LiveTVText.string("livetv.theme.roseGradient", "Rosé gradient")
            case .mint: return LiveTVText.string("livetv.theme.mint", "Mint")
            }
        }
    }

    // MARK: Programme colours

    enum GenreColours: String, CaseIterable, Sendable {
        /// The thin bar on the cell's leading edge.
        case bar
        /// The whole cell in the genre's colour.
        case tint
        case off

        var name: String {
            switch self {
            case .bar: return LiveTVText.string("livetv.theme.bar", "Bar")
            case .tint: return LiveTVText.string("livetv.theme.tint", "Tint")
            case .off: return LiveTVText.string("livetv.theme.off", "Off")
            }
        }

        var detail: String {
            switch self {
            case .bar: return LiveTVText.string("livetv.theme.barSub", "A thin bar in the genre's colour")
            case .tint: return LiveTVText.string("livetv.theme.tintSub", "The whole programme in the genre's colour")
            case .off: return LiveTVText.string("livetv.theme.offSub", "The background's colour only")
            }
        }
    }

    // MARK: Drawing

    var palette: Background.Palette { background.palette }

    /// A cell, row or tile fill at `opacity`, in the background's tint.
    func surface(_ opacity: Double) -> Color { palette.surface.opacity(opacity) }

    /// The accent bar for `genre`; nil when programme colours aren't bars.
    func genreBar(_ genre: LiveTVGenre) -> Color? {
        genreColours == .bar ? LiveTVGenreStyle.color(genre) : nil
    }

    /// A programme cell's fill when programme colours tint the whole cell.
    /// The same whether the programme has ended, is on or is still to come:
    /// a cell not in focus looks the same wherever it sits on the timeline.
    func genreFill(_ genre: LiveTVGenre, status: LiveTVGuideLayout.Status) -> Color? {
        guard genreColours == .tint, let color = LiveTVGenreStyle.color(genre) else { return nil }
        return color.opacity(0.24)
    }
}

/// The Live TV background in the chosen colours: the gradient, plus the
/// background's glow when it has one.
struct LiveTVThemeBackground: View {
    var body: some View {
        let palette = LiveTVTheme.shared.palette
        ZStack {
            LinearGradient(stops: [.init(color: palette.top, location: 0),
                                   .init(color: palette.mid, location: 0.46),
                                   .init(color: palette.bottom, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            if let glow = palette.glow {
                RadialGradient(colors: [glow.opacity(0.24), .clear], center: palette.glowCenter,
                               startRadius: 0, endRadius: 620)
                    .scaleEffect(x: 1.6, y: 1, anchor: palette.glowCenter)
            }
        }
        .animation(LiveTVTokens.crossfade, value: LiveTVTheme.shared.background)
    }
}

private func hex(_ value: String) -> Color { Color(liveTVHex: value) }
private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
#endif
