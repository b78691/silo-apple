#if os(tvOS)
import SwiftUI

/// Settings › Display › Guide colours, Background, Selection, Programme
/// colours: a list on the left, a sample of the guide on the right. Moving
/// through the list tries each choice at once (the whole screen takes it);
/// Select keeps it, Back puts the previous colours back.
struct LiveTVThemePicker: View {
    enum Kind: String, Identifiable {
        case preset, background, selection, genre
        var id: String { rawValue }
    }

    let kind: Kind
    var onDone: () -> Void

    @State private var original: (LiveTVTheme.Background, LiveTVTheme.Selection, LiveTVTheme.GenreColours)?
    @FocusState private var focus: String?
    private let theme = LiveTVTheme.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            VStack(alignment: .leading, spacing: 8) {
                Text(Self.title(kind)).font(.liveTV(46, .bold)).tracking(-1)
                Text(LiveTVText.string("livetv.theme.hint", "Move through the list to try a look. Select keeps it; Back puts yours back."))
                    .font(.liveTV(19))
                    .foregroundStyle(LiveTVTokens.Color.white(0.6))
            }
            .padding(.leading, 88).padding(.top, 110)

            list
                .frame(width: 620, height: 800)
                .padding(.leading, 76).padding(.top, 230)

            LiveTVThemeSample()
                .frame(width: 1060, height: 600)
                .padding(.leading, 772).padding(.top, 290)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        // Starts on the choice in use (set before the first layout, so it
        // isn't lost the way an assignment in onAppear can be).
        .defaultFocus($focus, currentID)
        .onAppear {
            if original == nil { original = (theme.background, theme.selection, theme.genreColours) }
        }
        .onChange(of: focus) { _, id in
            guard let id, let option = options.first(where: { $0.id == id }) else { return }
            withAnimation(LiveTVTokens.crossfade) { option.apply() }
        }
        .onExitCommand {
            if let original {
                withAnimation(LiveTVTokens.crossfade) {
                    theme.background = original.0
                    theme.selection = original.1
                    theme.genreColours = original.2
                }
            }
            onDone()
        }
    }

    private var list: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(options) { option in
                    Button {
                        option.apply()
                        onDone()
                    } label: {
                        HStack(spacing: 20) {
                            option.swatch
                                .frame(width: 76, height: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name).font(.liveTV(23, .medium))
                                if let detail = option.detail {
                                    Text(detail).font(.liveTV(16)).opacity(0.62).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if option.id == originalID {
                                Image(systemName: "checkmark").font(.system(size: 20, weight: .bold))
                            }
                        }
                        .padding(.horizontal, 20)
                        .frame(height: 74)
                    }
                    .buttonStyle(LiveTVSettingsRowStyle(radius: 16, scale: 1.02, selected: false))
                    .focused($focus, equals: option.id)
                }
            }
            .padding(12)
        }
        .scrollClipDisabled()
    }

    // MARK: Options

    struct Option: Identifiable {
        var id: String
        var name: String
        var detail: String?
        var swatch: AnyView
        var apply: () -> Void
    }

    private var options: [Option] {
        switch kind {
        case .preset:
            return LiveTVThemePreset.all.map { preset in
                Option(id: preset.id, name: preset.name,
                       detail: preset.background.name + " · " + preset.selection.name,
                       swatch: AnyView(LiveTVThemeSwatch(background: preset.background, selection: preset.selection))) {
                    theme.background = preset.background
                    theme.selection = preset.selection
                }
            }
        case .background:
            return LiveTVTheme.Background.allCases.map { background in
                Option(id: background.rawValue, name: background.name, detail: nil,
                       swatch: AnyView(LiveTVThemeSwatch(background: background, selection: nil))) {
                    theme.background = background
                }
            }
        case .selection:
            return LiveTVTheme.Selection.allCases.map { selection in
                Option(id: selection.rawValue, name: selection.name, detail: nil,
                       swatch: AnyView(LiveTVThemeSwatch(background: nil, selection: selection))) {
                    theme.selection = selection
                }
            }
        case .genre:
            return LiveTVTheme.GenreColours.allCases.map { style in
                Option(id: style.rawValue, name: style.name, detail: style.detail,
                       swatch: AnyView(LiveTVGenreSwatch(style: style))) {
                    theme.genreColours = style
                }
            }
        }
    }

    /// The option the theme shows now.
    private var currentID: String? {
        switch kind {
        case .preset: return LiveTVThemePreset.matching(theme.background, theme.selection)?.id
        case .background: return theme.background.rawValue
        case .selection: return theme.selection.rawValue
        case .genre: return theme.genreColours.rawValue
        }
    }

    /// The option that was chosen when the picker opened (ticked).
    private var originalID: String? {
        guard let original else { return currentID }
        switch kind {
        case .preset: return LiveTVThemePreset.matching(original.0, original.1)?.id
        case .background: return original.0.rawValue
        case .selection: return original.1.rawValue
        case .genre: return original.2.rawValue
        }
    }

    static func title(_ kind: Kind) -> String {
        switch kind {
        case .preset: return LiveTVText.string("livetv.theme.guideColours", "Guide colours")
        case .background: return LiveTVText.string("livetv.theme.background", "Background")
        case .selection: return LiveTVText.string("livetv.theme.selection", "Selection")
        case .genre: return LiveTVText.string("livetv.theme.genreColours", "Programme colours")
        }
    }
}

/// The designed pairings of a background and a selection.
struct LiveTVThemePreset: Identifiable {
    var background: LiveTVTheme.Background
    var selection: LiveTVTheme.Selection
    var id: String { background.rawValue + "+" + selection.rawValue }

    /// A pairing's own name: the background's, or both for a mix.
    var name: String {
        selection == .white || selection == background.matchingSelection
            ? background.name : background.name + " + " + selection.name
    }

    static let all: [LiveTVThemePreset] = {
        let whites: [LiveTVTheme.Background] = [.silo, .graphite, .midnight, .plum, .pitch, .oled]
        let coloured: [LiveTVTheme.Background] = [.aurora, .ember, .synthwave, .ocean, .gold, .rose,
                                                  .frost, .cinema, .lagoon, .dusk, .cosmos, .espresso,
                                                  .jade, .neonCity, .sakura, .sapphire, .opal, .copper]
        var presets = whites.map { LiveTVThemePreset(background: $0, selection: .white) }
        presets += coloured.map { LiveTVThemePreset(background: $0, selection: $0.matchingSelection) }
        presets += [
            LiveTVThemePreset(background: .midnight, selection: .ember),
            LiveTVThemePreset(background: .graphite, selection: .aurora),
            LiveTVThemePreset(background: .oled, selection: .gold),
            LiveTVThemePreset(background: .pitch, selection: .mint),
        ]
        return presets
    }()

    static func matching(_ background: LiveTVTheme.Background, _ selection: LiveTVTheme.Selection) -> LiveTVThemePreset? {
        all.first { $0.background == background && $0.selection == selection }
    }

    /// The Guide colours row: the pairing's name, or the two halves.
    static func label(_ background: LiveTVTheme.Background, _ selection: LiveTVTheme.Selection) -> String {
        matching(background, selection)?.name ?? background.name + " + " + selection.name
    }
}

// MARK: - Swatches and sample

/// A background (a rounded gradient tile), a selection (a pill), or a
/// selection pill on its background.
struct LiveTVThemeSwatch: View {
    var background: LiveTVTheme.Background?
    var selection: LiveTVTheme.Selection?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            if let palette = background?.palette {
                shape.fill(LinearGradient(colors: [palette.top, palette.mid, palette.bottom],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay {
                        if let glow = palette.glow {
                            shape.fill(RadialGradient(colors: [glow.opacity(0.45), .clear], center: palette.glowCenter,
                                                      startRadius: 0, endRadius: 50))
                        }
                    }
                    .overlay(shape.strokeBorder(LiveTVTokens.Color.white(0.22), lineWidth: 1.5))
            }
            if let selection {
                Capsule().fill(selection.fill)
                    .frame(width: background == nil ? 76 : 46, height: background == nil ? 34 : 18)
                    .shadow(color: selection == .white ? .clear : selection.shadow.opacity(0.6), radius: 6)
            }
        }
    }
}

/// Three small cells in genre colours, drawn the way `style` draws them.
struct LiveTVGenreSwatch: View {
    var style: LiveTVTheme.GenreColours

    var body: some View {
        VStack(spacing: 4) {
            ForEach([LiveTVGenre.sports, .movies, .news], id: \.self) { genre in
                let color = LiveTVGenreStyle.color(genre) ?? .white
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(style == .tint ? color.opacity(0.45) : LiveTVTokens.Color.white(0.12))
                    .overlay(alignment: .leading) {
                        if style == .bar { Capsule().fill(color).frame(width: 4).padding(.vertical, 2).padding(.leading, 3) }
                    }
                    .frame(height: 12)
            }
        }
    }
}

/// A small guide in the current colours: hero, Watch Live, four rows of
/// programmes with one selected.
struct LiveTVThemeSample: View {
    private struct Cell { var title: String; var time: String; var width: CGFloat; var genre: LiveTVGenre
        var status: LiveTVGuideLayout.Status; var selected = false; var progress: Double? = nil }
    private struct Row { var channel: String; var cells: [Cell] }

    private let rows: [Row] = [
        Row(channel: "News 24", cells: [
            Cell(title: "Morning Briefing", time: "06:00 – 09:00", width: 170, genre: .news, status: .past),
            Cell(title: "The Big Match", time: "16:00 – 18:00", width: 300, genre: .sports, status: .live, progress: 0.55),
            Cell(title: "Evening News", time: "18:00", width: 320, genre: .news, status: .upcoming)]),
        Row(channel: "Sports 1", cells: [
            Cell(title: "Match Review", time: "14:00 – 16:00", width: 240, genre: .sports, status: .past),
            Cell(title: "Super Sunday", time: "16:00 – 19:00", width: 250, genre: .sports, status: .live,
                 selected: true, progress: 0.4),
            Cell(title: "Monday Night Football", time: "19:00", width: 300, genre: .sports, status: .upcoming)]),
        Row(channel: "Cinema", cells: [
            Cell(title: "Desert Planet", time: "15:10 – 17:55", width: 470, genre: .movies, status: .live, progress: 0.6),
            Cell(title: "First Contact", time: "18:00", width: 320, genre: .movies, status: .upcoming)]),
        Row(channel: "Kids", cells: [
            Cell(title: "Cartoon Club", time: "15:00 – 16:00", width: 190, genre: .kids, status: .past),
            Cell(title: "History Hunters", time: "16:00 – 17:00", width: 280, genre: .kids, status: .live, progress: 0.7),
            Cell(title: "Science Lab", time: "17:00", width: 320, genre: .documentary, status: .upcoming)]),
    ]

    var body: some View {
        let theme = LiveTVTheme.shared
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "SPORTS 1 · LIVE").font(.liveTV(15, .semibold)).tracking(1.5).opacity(0.6)
                    Text(verbatim: "Super Sunday").font(.liveTV(40, .bold))
                    Text(LiveTVText.string("livetv.theme.sampleSub", "A sample of the guide in these colours"))
                        .font(.liveTV(17)).opacity(0.65)
                    Text(LiveTVText.watchLive)
                        .font(.liveTV(19, .semibold))
                        .padding(.horizontal, 24).frame(height: 44)
                        .foregroundStyle(Color.liveTVSelectionText)
                        .background(Capsule().fill(theme.selection.fill))
                        .padding(.top, 10)
                }
                Spacer()
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Color(liveTVHex: "#3b5d3a"), Color(liveTVHex: "#0c1a12")],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 300, height: 169)
            }
            .padding(.bottom, 30)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows, id: \.channel) { row in
                    HStack(spacing: 8) {
                        Text(verbatim: row.channel)
                            .font(.liveTV(18, .semibold))
                            .padding(.horizontal, 14)
                            .frame(width: 150, height: 62, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.surface(0.05)))
                        ForEach(row.cells, id: \.title) { cell in
                            cellView(cell, theme: theme)
                        }
                    }
                }
            }
        }
        .padding(36)
        .background(LiveTVThemeBackground())
        .clipShape(shape)
        .overlay(shape.strokeBorder(LiveTVTokens.Color.white(0.12), lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 20)
    }

    private func cellView(_ cell: Cell, theme: LiveTVTheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let unfocused = theme.genreFill(cell.genre, status: cell.status) ?? theme.surface(
            cell.status == .past ? 0.035 : cell.status == .live ? 0.11 : 0.06)
        let text: Color = cell.selected ? .liveTVSelectionText
            : cell.status == .past ? LiveTVTokens.Color.white(0.55) : .white
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: cell.title).font(.liveTV(17, .semibold)).lineLimit(1)
            Text(verbatim: cell.time).font(.liveTV(13)).opacity(0.62).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(width: cell.width, height: 62, alignment: .leading)
        .overlay(alignment: .bottom) {
            if let progress = cell.progress {
                LiveTVProgressBar(fraction: progress, height: 3,
                                  track: cell.selected ? Color.black.opacity(0.12) : LiveTVTokens.Color.white(0.18),
                                  fill: cell.selected ? Color.liveTVSelectionText : .white)
                    .padding(.horizontal, 14).padding(.bottom, 7)
            }
        }
        .overlay(alignment: .leading) {
            if !cell.selected, let bar = theme.genreBar(cell.genre) {
                Capsule().fill(bar.opacity(cell.status == .past ? 0.45 : 0.9))
                    .frame(width: 4).padding(.vertical, 12).padding(.leading, 5)
            }
        }
        .foregroundStyle(text)
        .clipShape(shape)
        .background(shape.liveTVSelectionFill(unfocused, focused: cell.selected, shadowOpacity: 0.55,
                                              radius: 18, y: 14))
        .scaleEffect(cell.selected ? 1.05 : 1)
        .zIndex(cell.selected ? 1 : 0)
    }
}
#endif
