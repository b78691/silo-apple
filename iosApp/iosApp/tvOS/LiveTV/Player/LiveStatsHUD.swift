#if os(tvOS)
import AetherEngine
import SwiftUI

/// Playback stats (design 05): a frosted panel top-right, refreshed every
/// second from `liveTelemetry`, the clock and the format publishers. A value
/// the engine doesn't expose shows "–".
struct LiveStatsHUD: View {
    @Bindable var model: LivePlayerModel
    @State private var pulse = false
    /// Compact: the numbers only, a small panel in the corner.
    @State private var compact = false
    /// Close (the header shows Close and Compact when given).
    var onClose: (() -> Void)? = nil

    private static let dash = "–"

    var body: some View {
        let stats = LiveStatsSnapshot(model: model)
        VStack(alignment: .leading, spacing: 0) {
            header
            bitrate(stats).padding(.top, 22)
            if !compact {
                chart(stats).frame(height: 110).padding(.top, 12)
                HStack {
                    Text(LiveTVText.string("livetv.hud.ago", "60s ago"))
                    Spacer()
                    Text(LiveTVText.string("livetv.hud.scale", "Scale 0–10 Mbps · dashed = average"))
                    Spacer()
                    Text(LiveTVText.string("livetv.hud.now", "Now"))
                }
                .font(.liveTV(14))
                .foregroundStyle(LiveTVTokens.Color.white(0.5))
                .padding(.top, 6)
            }

            HStack(spacing: 12) {
                tile(LiveTVText.string("livetv.hud.buffer", "BUFFER"),
                     value: stats.buffer.map { String(format: "%.1f s", $0) } ?? Self.dash,
                     caption: stats.buffer.map { $0 >= 6 ? LiveTVText.string("livetv.hud.healthy", "Healthy")
                                                       : LiveTVText.string("livetv.hud.low", "Low") } ?? Self.dash,
                     fraction: (stats.buffer ?? 0) / 20, color: LiveTVTokens.Color.success)
                tile(LiveTVText.string("livetv.hud.latency", "LIVE LATENCY"),
                     value: String(format: "%.1f s", model.secondsBehindNow),
                     caption: LiveTVText.string("livetv.hud.behind", "Behind live edge"),
                     fraction: model.secondsBehindNow / 12, color: LiveTVTokens.Color.warning)
                tile(LiveTVText.string("livetv.hud.dropped", "DROPPED FRAMES"),
                     value: stats.dropped.map(String.init) ?? Self.dash,
                     caption: LiveTVText.string("livetv.hud.ofRendered", "of \(Self.dash) rendered"),
                     fraction: stats.dropped == nil ? 0 : 0.02, color: .white)
            }
            .padding(.top, 22)

            if !compact {
                HStack(alignment: .top, spacing: 36) {
                    VStack(alignment: .leading, spacing: 0) {
                        caption(LiveTVText.string("livetv.hud.video", "VIDEO")).padding(.bottom, 8)
                        row(LiveTVText.string("livetv.hud.codec", "Codec"), stats.videoCodec)
                        row(LiveTVText.string("livetv.hud.resolution", "Resolution"), stats.resolution)
                        row(LiveTVText.string("livetv.hud.frameRate", "Frame rate"), stats.frameRate)
                        row(LiveTVText.string("livetv.hud.colour", "Colour"), stats.colour)
                        row(LiveTVText.string("livetv.hud.decoder", "Decoder"), stats.decoder)
                        caption(LiveTVText.string("livetv.hud.audio", "AUDIO")).padding(.top, 18).padding(.bottom, 8)
                        row(LiveTVText.string("livetv.hud.codec", "Codec"), stats.audioCodec)
                        row(LiveTVText.string("livetv.hud.channels", "Channels"), stats.audioChannels)
                        row(LiveTVText.string("livetv.hud.sampleRate", "Sample rate"), stats.sampleRate)
                        row(LiveTVText.string("livetv.hud.audioBitrate", "Bitrate"), stats.audioBitrate)
                        if let output = stats.audioOutput {
                            row(LiveTVText.string("livetv.hud.output", "Output"), output)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        caption(LiveTVText.string("livetv.hud.stream", "STREAM")).padding(.bottom, 8)
                        row(LiveTVText.string("livetv.hud.protocol", "Protocol"), stats.protocolName)
                        row(LiveTVText.string("livetv.hud.container", "Container"), stats.container)
                        row(LiveTVText.string("livetv.hud.segment", "Segment"), stats.segment)
                        row(LiveTVText.string("livetv.hud.throughput", "Throughput"), stats.throughput)
                        row(LiveTVText.string("livetv.hud.segments", "Segments"), Self.dash)
                        row(LiveTVText.string("livetv.hud.errors", "Errors"),
                            LiveTVText.string("livetv.hud.errorsValue", "\(stats.errors) · \(model.reconnects) reconnects"))
                        caption(LiveTVText.string("livetv.hud.source", "SOURCE")).padding(.top, 18).padding(.bottom, 8)
                        row(LiveTVText.string("livetv.hud.provider", "Provider"), "Xtream Codes")
                        row(LiveTVText.string("livetv.hud.streamID", "Stream ID"), "\(model.channel.streamID)")
                        row(LiveTVText.string("livetv.hud.uptime", "Uptime"), Self.hms(model.now.timeIntervalSince(model.startedAt)))
                        // Refreshed with the panel's one-second clock (`model.now`).
                        row(LiveTVText.string("livetv.hud.memory", "App memory"), LiveTVMemory.label())
                    }
                }
                .padding(.top, 24)
            }
        }
        .padding(30)
        .frame(width: compact ? 560 : 760)
        .background {
            // The design's rgba(16,19,24,.74) over a blur, made a little more
            // opaque instead: the panel can stay up for a whole programme,
            // and a blur would re-render the video under it every frame.
            // The shadow comes from this shape, not the changing figures.
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color(red: 16 / 255, green: 19 / 255, blue: 24 / 255).opacity(0.86))
                .shadow(color: .black.opacity(0.5), radius: 40, y: 40)
        }
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(LiveTVTokens.Color.white(0.1), lineWidth: 0.5))
        .foregroundStyle(.white)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                withAnimation(.easeInOut(duration: 0.5)) { pulse.toggle() }
            }
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 12) {
                Text(LiveTVText.string("livetv.hud.title", "PLAYBACK STATS"))
                    .font(.liveTV(16, .heavy)).tracking(2.4)
                if case .live = model.mode {
                    HStack(spacing: 7) {
                        Circle().fill(.white).frame(width: 7, height: 7).opacity(pulse ? 0.35 : 1)
                        Text(LiveTVText.live).font(.liveTV(13, .bold)).tracking(1.4)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(LiveTVTokens.Color.live))
                }
            }
            Spacer()
            if let onClose {
                // Compact: just the numbers, a small panel in the corner.
                hudButton(compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                          label: compact ? LiveTVText.string("livetv.hud.expand", "Show all stats")
                                         : LiveTVText.string("livetv.hud.compact", "Compact stats")) {
                    withAnimation(LiveTVTokens.ease(0.35)) { compact.toggle() }
                }
                hudButton("xmark", label: LiveTVText.string("livetv.hud.close", "Close stats"), action: onClose)
            } else {
                Text(LiveTVText.string("livetv.hud.updates", "Updates every second"))
                    .font(.liveTV(15))
                    .foregroundStyle(LiveTVTokens.Color.white(0.55))
            }
        }
        .frame(height: 44)
        .focusSection()
    }

    private func hudButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white, themed: false))
        .accessibilityLabel(Text(label))
    }

    private func bitrate(_ s: LiveStatsSnapshot) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                caption(LiveTVText.string("livetv.hud.videoBitrate", "VIDEO BITRATE"))
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(s.current.map { String(format: "%.2f", $0) } ?? Self.dash)
                        .font(.liveTV(50, .bold).monospacedDigit()).tracking(-1)
                    Text(verbatim: "Mbps").font(.liveTV(22, .semibold)).foregroundStyle(LiveTVTokens.Color.white(0.62))
                }
            }
            Spacer()
            HStack(spacing: 22) {
                stat(LiveTVText.string("livetv.hud.avg", "Avg"), s.average)
                stat(LiveTVText.string("livetv.hud.peak", "Peak"), s.peak)
                stat(LiveTVText.string("livetv.hud.lowest", "Low"), s.low)
            }
            .font(.liveTV(17).monospacedDigit())
            .padding(.bottom, 8)
        }
    }

    private func stat(_ label: String, _ value: Double?) -> some View {
        (Text(label + " ").foregroundColor(LiveTVTokens.Color.white(0.55))
            + Text(value.map { String(format: "%.1f", $0) } ?? Self.dash))
    }

    private func chart(_ s: LiveStatsSnapshot) -> some View {
        Canvas { context, size in
            let h = size.height, w = size.width
            for f in [0.25, 0.5, 0.75] {
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: h * f)); grid.addLine(to: CGPoint(x: w, y: h * f))
                context.stroke(grid, with: .color(.white.opacity(0.07)), lineWidth: 1)
            }
            let values = s.series
            guard values.count >= 2 else { return }
            let y = { (v: Double) -> CGFloat in h - CGFloat(min(max(v, 0), 10) / 10) * h }
            let step = w / CGFloat(max(values.count - 1, 1))
            var line = Path()
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: CGFloat(i) * step, y: y(v))
                if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            var area = line
            area.addLine(to: CGPoint(x: CGFloat(values.count - 1) * step, y: h))
            area.addLine(to: CGPoint(x: 0, y: h))
            area.closeSubpath()
            context.fill(area, with: .color(.white.opacity(0.09)))
            if let avg = s.average {
                var avgLine = Path()
                avgLine.move(to: CGPoint(x: 0, y: y(avg))); avgLine.addLine(to: CGPoint(x: w, y: y(avg)))
                context.stroke(avgLine, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 6]))
            }
            context.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            let end = CGPoint(x: CGFloat(values.count - 1) * step, y: y(values.last!))
            context.fill(Path(ellipseIn: CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10)), with: .color(.white))
        }
    }

    private func tile(_ title: String, value: String, caption text: String, fraction: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            caption(title)
            Text(value).font(.liveTV(30, .bold).monospacedDigit())
            Text(text).font(.liveTV(15)).foregroundStyle(LiveTVTokens.Color.white(0.6)).lineLimit(1)
            LiveTVProgressBar(fraction: fraction, height: 4, track: LiveTVTokens.Color.white(0.15), fill: color)
                .padding(.top, 8)
                .animation(LiveTVTokens.ease(0.6), value: fraction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LiveTVTokens.Color.white(0.06)))
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.liveTV(14, .bold)).tracking(1.8).foregroundStyle(LiveTVTokens.Color.white(0.58))
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(LiveTVTokens.Color.white(0.6))
            Spacer(minLength: 12)
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing).lineLimit(1)
        }
        .font(.liveTV(18).monospacedDigit())
        .frame(height: 30)
    }

    static func hms(_ seconds: TimeInterval) -> String {
        let s = max(Int(seconds), 0)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

/// HUD values read once per refresh. Demo mode (no engine) fills them with
/// the design's sample values.
struct LiveStatsSnapshot {
    var series: [Double] = []
    var current: Double?
    var average: Double?
    var peak: Double?
    var low: Double?
    var buffer: Double?
    var dropped: Int?
    var videoCodec = "–", resolution = "–", frameRate = "–", colour = "–", decoder = "–"
    var audioCodec = "–", audioChannels = "–", sampleRate = "–", audioBitrate = "–"
    var audioOutput: String?
    var protocolName = "–", container = "–", segment = "–", throughput = "–"
    var errors = 0

    @MainActor
    init(model: LivePlayerModel) {
        series = model.samples.compactMap(\.bitrateMbps)
        current = series.last
        if !series.isEmpty {
            average = series.reduce(0, +) / Double(series.count)
            peak = series.max()
            low = series.min()
        }
        // What this channel actually plays in (its remembered format or the
        // fallback), not just the setting.
        if case .catchUp = model.mode {
            protocolName = "Catch-up · timeshift"
        } else {
            protocolName = model.currentFormat == .hls ? "HLS · .m3u8" : "MPEG-TS · .ts"
        }
        guard let engine = model.engine else {
            // Demo: the values drawn in design 05.
            buffer = 12.8; dropped = 5
            videoCodec = "H.264 High"; resolution = "1920×1080"; frameRate = "50.0 fps"
            colour = "SDR · BT.709"; decoder = "VideoToolbox (HW)"
            audioCodec = "AAC-LC"; audioChannels = "Stereo 2.0"; sampleRate = "48 kHz"; audioBitrate = "192 kbps"
            container = "MPEG-TS"; segment = "6.0 s"; throughput = "50.9 Mbps"
            return
        }
        let t = engine.liveTelemetry
        buffer = t?.forwardBufferSeconds
        dropped = t?.droppedFrameCount
        if let mbps = t?.networkThroughputMbps { throughput = String(format: "%.1f Mbps", mbps) }
        if let codec = engine.sourceVideoCodecName {
            let profile = engine.sourceVideoStreamFormat?.profile.map { " \($0)" } ?? ""
            videoCodec = Self.videoCodec(codec) + profile
        }
        if engine.sourceVideoWidth > 0 {
            resolution = "\(engine.sourceVideoWidth)×\(engine.sourceVideoHeight)"
        }
        if let fps = t?.observedFps ?? engine.sourceVideoFrameRate { frameRate = String(format: "%.1f fps", fps) }
        let range: String
        switch engine.videoFormat {
        case .sdr: range = "SDR"
        case .hdr10: range = "HDR10"
        case .hdr10Plus: range = "HDR10+"
        case .dolbyVision: range = "Dolby Vision"
        case .hlg: range = "HLG"
        @unknown default: range = "–"
        }
        colour = [range, engine.sourceVideoStreamFormat?.colorPrimariesLabel].compactMap { $0 }.joined(separator: " · ")
        if let decoder = engine.activeVideoDecoder { self.decoder = decoder }
        if let index = engine.activeAudioTrackIndex, let track = engine.audioTracks.first(where: { $0.id == index }) {
            let isTrueHD = track.codec.lowercased() == "truehd"
            let objectAudio = (isTrueHD || track.isDTSX) && AetherObjectAudioPolicy.isAvailable
                && LiveTVSettings.shared.trueHDAtmos
            audioCodec = objectAudio ? (isTrueHD ? "TrueHD Atmos" : "DTS:X") : LivePlayerModel.codecName(track.codec)
            audioChannels = track.channelLayout ?? (track.channels > 0 ? "\(track.channels) ch" : "–")
            if track.sampleRate > 0 { sampleRate = "\(track.sampleRate / 1000) kHz" }
            if track.bitrate > 0 { audioBitrate = "\(track.bitrate / 1000) kbps" }
            // What actually reaches the output (never "passthrough": tvOS
            // can't bitstream TrueHD).
            audioOutput = Self.delivery(engine.audioDelivery, objectAudio: objectAudio)
        }
        if let container = engine.sourceContainerFormat { self.container = Self.container(container) }
        if let target = engine.liveTargetDurationSeconds { segment = String(format: "%.1f s", target) }
        if case .failed = model.phase { errors = 1 }
    }

    static func videoCodec(_ name: String) -> String {
        switch name.lowercased() {
        case "h264": return "H.264"
        case "hevc", "h265": return "HEVC"
        case "mpeg2video": return "MPEG-2"
        case "av1": return "AV1"
        default: return name.uppercased()
        }
    }

    static func container(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("mpegts") { return "MPEG-TS" }
        if n.contains("hls") || n.contains("applehttp") { return "HLS" }
        if n.contains("mp4") || n.contains("mov") { return "MP4" }
        return name.uppercased()
    }

    static func delivery(_ d: AudioDelivery, objectAudio: Bool) -> String? {
        switch d {
        case .streamCopy: return "Bitstream"
        case .bridged: return "Multichannel PCM"
        case .decoded: return objectAudio ? "Atmos (APAC) / multichannel PCM" : "Decoded PCM"
        case .playerManaged: return "System"
        case .none, .noAudioInSource, .droppedNoPipeline: return nil
        }
    }
}
#endif
