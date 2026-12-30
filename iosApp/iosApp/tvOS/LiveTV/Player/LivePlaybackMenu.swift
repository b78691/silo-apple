#if os(tvOS)
import AetherEngine
import SwiftUI

/// Playback Menu: a frosted panel on the right with the stream's audio
/// tracks and subtitles (the current one ticked), the stats HUD switch and
/// Restart Stream. Back closes it.
struct LivePlaybackMenu: View {
    @Bindable var model: LivePlayerModel
    var onClose: () -> Void
    /// "Go to channel number": the player opens its number pad.
    var onNumberPad: () -> Void = {}
    /// Adds the channel to Favourites or takes it out (the player does it).
    var onFavourite: () -> Void = {}

    enum Item: Hashable {
        case audio(Int), subtitle(Int?), stats, matchStats, matchLayout, restart, numberPad, favourite, sleep(Int)
        case format(XtreamLiveFormat), version(String)
    }

    static func formatLabel(_ format: XtreamLiveFormat) -> String {
        switch format {
        case .mpegTS: return "MPEG-TS (.ts)"
        case .hls: return "HLS (.m3u8)"
        }
    }
    @FocusState private var focus: Item?
    /// Re-read engine state after a pick (the engine isn't observed here).
    @State private var revision = 0
    /// The channel's other versions, read from the cache as the menu opens.
    @State private var versions: [IPTVChannelVersion] = []

    var body: some View {
        let _ = revision
        VStack(alignment: .leading, spacing: 0) {
            Text(LiveTVText.string("livetv.player.menu", "Playback Menu"))
                .font(.liveTV(30, .bold))
                .padding(.bottom, 22)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    section(LiveTVText.string("livetv.menu.audio", "AUDIO")) {
                        let tracks = model.engine?.audioTracks ?? []
                        if tracks.isEmpty {
                            emptyRow(LiveTVText.string("livetv.menu.noAudio", "Default track"))
                        }
                        ForEach(tracks, id: \.id) { track in
                            row(Self.audioLabel(track), detail: track.language?.uppercased(),
                                checked: model.engine?.activeAudioTrackIndex == track.id, item: .audio(track.id)) {
                                model.pickAudio(track)
                                revision += 1
                            }
                        }
                    }
                    section(LiveTVText.string("livetv.menu.subtitles", "SUBTITLES")) {
                        let active = model.engine?.activeSubtitleTrackIndex
                        row(LiveTVText.string("livetv.menu.off", "Off"), detail: nil, checked: active == nil,
                            item: .subtitle(nil)) {
                            model.pickSubtitle(nil)
                            revision += 1
                        }
                        ForEach(model.engine?.subtitleTracks ?? [], id: \.id) { track in
                            row(track.name.isEmpty ? (track.language ?? "Track \(track.id)") : track.name,
                                detail: track.language?.uppercased(), checked: active == track.id, item: .subtitle(track.id)) {
                                model.pickSubtitle(track)
                                revision += 1
                            }
                        }
                    }
                    versionRows
                    section(LiveTVText.string("livetv.menu.display", "DISPLAY")) {
                        Button {
                            model.statsVisible.toggle()
                        } label: {
                            HStack {
                                Text(LiveTVText.string("livetv.menu.stats", "Playback stats")).font(.liveTV(22, .medium))
                                Spacer()
                                LiveTVSwitch(isOn: model.statsVisible)
                            }
                            .padding(.horizontal, 22)
                            .frame(height: 64)
                        }
                        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false, themed: false))
                        .focused($focus, equals: .stats)
                        matchStatsRows
                    }
                    section(LiveTVText.string("livetv.menu.channel", "CHANNEL")) {
                        row(model.isFavourite ? LiveTVText.string("livetv.more.unfavourite", "Remove from Favourites")
                                : LiveTVText.string("livetv.more.favourite", "Add to Favourites"),
                            detail: nil, checked: false, item: .favourite,
                            systemImage: model.isFavourite ? "star.fill" : "star") {
                            onFavourite()
                        }
                        row(LiveTVText.string("livetv.menu.number", "Go to channel number"), detail: nil, checked: false,
                            item: .numberPad, systemImage: "number") {
                            onNumberPad()
                        }
                    }
                    section(LiveTVText.string("livetv.menu.sleep", "SLEEP TIMER")) {
                        // 0 = off, -1 = end of the programme on now.
                        ForEach([0, 30, 60, 90, -1], id: \.self) { minutes in
                            row(Self.sleepLabel(minutes, programmeEnd: model.programme?.stop), detail: nil,
                                checked: model.sleepChoice == minutes, item: .sleep(minutes)) {
                                switch minutes {
                                case 0: model.setSleepTimer(minutes: nil)
                                case -1: model.setSleepTimer(minutes: nil, atProgrammeEnd: true)
                                default: model.setSleepTimer(minutes: minutes)
                                }
                            }
                            .disabled(minutes == -1 && model.programme == nil)
                        }
                    }
                    section(LiveTVText.string("livetv.menu.stream", "STREAM")) {
                        row(LiveTVText.string("livetv.menu.restart", "Restart stream"), detail: nil, checked: false,
                            item: .restart, systemImage: "arrow.clockwise") {
                            model.restart()
                            onClose()
                        }
                        formatRows
                    }
                }
                .padding(.bottom, 40)
                .padding(.horizontal, 4)
            }
            .scrollClipDisabled()
        }
        .padding(30)
        .frame(width: 620, height: 1080 - 144, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.74))
        }
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.5), radius: 40, y: 40)
        .foregroundStyle(.white)
        .focusSection()
        .onExitCommand(perform: onClose)
        .task { versions = await model.otherVersions() }
        .onAppear {
            if let index = model.engine?.activeAudioTrackIndex { focus = .audio(index) } else { focus = .stats }
        }
    }

    /// The channel in other qualities and from other providers, the playing
    /// one ticked. Not shown when there is only the one.
    @ViewBuilder
    private var versionRows: some View {
        if !versions.isEmpty {
            section(LiveTVText.string("livetv.menu.versions", "VERSIONS")) {
                row(model.channel.name, detail: model.providerName, checked: true,
                    item: .version(IPTVChannelVersion.id(model.channel))) { onClose() }
                ForEach(versions.prefix(12)) { version in
                    row(version.channel.name, detail: version.providerName ?? model.providerName, checked: false,
                        item: .version(version.id)) {
                        model.play(version)
                        onClose()
                    }
                }
            }
        }
    }

    /// The stream's container for this channel (live only): picking the
    /// other one reopens the stream in it and remembers it for the channel.
    @ViewBuilder
    private var formatRows: some View {
        if case .live = model.mode {
            let playing = model.currentFormat
            ForEach([XtreamLiveFormat.mpegTS, .hls], id: \.self) { format in
                row(Self.formatLabel(format),
                    detail: format == playing ? LiveTVText.string("livetv.menu.formatPlaying", "Playing") : nil,
                    checked: format == playing, item: .format(format)) {
                    model.setFormat(format)
                    onClose()
                }
            }
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.liveTV(14, .bold)).tracking(1.8).foregroundStyle(LiveTVTokens.Color.white(0.55))
                .padding(.leading, 22)
            content()
        }
    }

    private func row(_ title: String, detail: String?, checked: Bool, item: Item, systemImage: String? = nil,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage ?? "checkmark")
                    .font(.system(size: 18, weight: .bold))
                    .opacity(systemImage != nil || checked ? 1 : 0)
                    .frame(width: 22)
                Text(title).font(.liveTV(22, .medium)).lineLimit(1)
                Spacer(minLength: 8)
                if let detail { Text(detail).font(.liveTV(17)).opacity(0.6) }
            }
            .padding(.horizontal, 22)
            .frame(height: 64)
        }
        .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false, themed: false))
        .focused($focus, equals: item)
    }

    /// Live match stats: only on a live channel showing a game stats can be
    /// had for. Showing the row asks for nothing; switching it on does.
    @ViewBuilder
    private var matchStatsRows: some View {
        let stats = model.matchStats
        if case .live = model.mode, let target = stats.target(channel: model.channel, programme: model.programme) {
            Button {
                stats.toggle(channel: model.channel, programme: model.programme)
            } label: {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LiveTVText.string("livetv.menu.matchStats", "Live match stats")).font(.liveTV(22, .medium))
                        Text(verbatim: "\(target.title) · \(target.espnEligible ? "ESPN" : "API-Sports")")
                            .font(.liveTV(16)).opacity(0.6).lineLimit(1)
                    }
                    Spacer()
                    LiveTVSwitch(isOn: stats.isOn)
                }
                .padding(.horizontal, 22)
                .frame(height: 88)
            }
            .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false, themed: false))
            .focused($focus, equals: .matchStats)
            if stats.isOn {
                row(LiveTVText.string("livetv.menu.matchLayout", "Stats layout"),
                    detail: stats.layout == .panel ? LiveTVText.string("livetv.menu.matchLayoutPanel", "Panel")
                        : LiveTVText.string("livetv.menu.matchLayoutTicker", "Ticker"),
                    checked: false, item: .matchLayout, systemImage: "rectangle.split.2x1") {
                    stats.layout = stats.layout == .panel ? .ticker : .panel
                }
            }
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text).font(.liveTV(20)).opacity(0.55).padding(.horizontal, 22).frame(height: 48)
    }

    static func sleepLabel(_ minutes: Int, programmeEnd: Date?) -> String {
        switch minutes {
        case 0: return LiveTVText.string("livetv.sleep.off", "Off")
        case -1:
            guard let end = programmeEnd else { return LiveTVText.string("livetv.sleep.endOfProgramme", "End of programme") }
            return LiveTVText.string("livetv.sleep.endAt", "End of programme (\(LiveTVGuideFormat.clock(end)))")
        default: return LiveTVText.string("livetv.sleep.minutes", "\(minutes) minutes")
        }
    }

    /// "English · AAC Stereo", "Dolby Digital+ 5.1", "TrueHD Atmos".
    static func audioLabel(_ t: TrackInfo) -> String {
        let objectAudio = AetherObjectAudioPolicy.isAvailable && IPTVSettings.shared.trueHDAtmos
        let codec = objectAudio && t.codec.lowercased() == "truehd" ? "TrueHD Atmos"
            : objectAudio && t.isDTSX ? "DTS:X"
            : LivePlayerModel.codecName(t.codec).capitalized
        let layout: String
        switch t.channels {
        case 1: layout = "Mono"
        case 2: layout = "Stereo"
        case 6: layout = "5.1"
        case 8: layout = "7.1"
        default: layout = t.channels > 0 ? "\(t.channels) ch" : ""
        }
        let name = t.name.isEmpty ? (t.language.flatMap { AppLanguage.formattingLocale.localizedString(forLanguageCode: $0) } ?? "") : t.name
        return [name, [codec, layout].filter { !$0.isEmpty }.joined(separator: " ")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
#endif
