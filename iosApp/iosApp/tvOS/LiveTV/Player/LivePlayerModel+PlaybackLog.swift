#if os(tvOS)
import AetherEngine
import AVFoundation
import Foundation

/// What the player writes to `LiveTVPlaybackLog`: the words for each event,
/// and snapshots of the engine (what the stream is, how it's doing).
extension LivePlayerModel {
    func plog(_ message: @autoclosure () -> String) {
        LiveTVPlaybackLog.shared.log("player", message())
    }

    /// "#101 BBC One HD (stream 12345, account 1a2b…)": no address, no login.
    var channelLabel: String {
        "#\(channel.number) \(channel.name) (stream \(channel.streamID), account \(channel.accountID.prefix(8)))"
    }

    var modeLabel: String {
        switch mode {
        case .live: return "live"
        case .catchUp(let p):
            return "catch-up \"\(p.title)\" \(LiveTVGuideFormat.range(p.start, p.stop))"
        }
    }

    /// The options a load was given (never its headers). `String(describing:)`
    /// so a field the engine makes optional, or not, reads the same.
    static func describe(_ options: LoadOptions) -> String {
        func d(_ value: Any?) -> String { value.map { String(describing: $0) } ?? "nil" }
        return [
            "isLive=\(d(options.isLive))",
            "join=\(d(options.liveJoinProfile))",
            "cushion=\(d(options.liveEdgeCushionSeconds))",
            "dvr=\(d(options.dvrWindowSeconds))",
            "startupGrace=\(d(options.liveStartupGraceSeconds))",
            "singleSegmentMin=\(d(options.liveStartupSingleSegmentMinimumSeconds))",
            "joinImmediately=\(d(options.liveJoinStartsImmediately))",
            "declaredDuration=\(d(options.declaredDurationSeconds))",
            "sequentialOrigin=\(d(options.sequentialOrigin))",
            "dv=\(d(options.dolbyVisionHandling))",
            "matchContent=\(d(options.matchContentEnabled))",
            "panelHDR=\(d(options.panelIsInHDRMode))",
            "audioBridge=\(d(options.audioBridgeMode))",
            "objectAudio=\(d(options.objectAudioRendering))",
            "deinterlace=\(d(options.deinterlaceMode))",
            "displayCriteria=\(d(options.displayCriteriaOwner))",
            "audioLangs=\(d(options.preferredAudioLanguages))",
        ].joined(separator: " ")
    }

    /// What the stream turned out to be.
    func streamSnapshot() -> String? {
        guard let engine else { return nil }
        var parts: [String] = []
        if engine.sourceVideoWidth > 0 { parts.append("video=\(engine.sourceVideoWidth)x\(engine.sourceVideoHeight)") }
        if let codec = engine.sourceVideoCodecName {
            parts.append("codec=\(codec)\(engine.sourceVideoStreamFormat?.profile.map { " \($0)" } ?? "")")
        }
        parts.append("source=\(engine.sourceVideoFormat) shown=\(engine.videoFormat)")
        if let primaries = engine.sourceVideoStreamFormat?.colorPrimariesLabel { parts.append("primaries=\(primaries)") }
        if let fps = engine.sourceVideoFrameRate { parts.append(String(format: "fps=%.3f", fps)) }
        if let decoder = engine.activeVideoDecoder { parts.append("decoder=\(decoder)") }
        if let container = engine.sourceContainerFormat { parts.append("container=\(container)") }
        if let target = engine.liveTargetDurationSeconds { parts.append(String(format: "segment=%.1fs", target)) }
        if let index = engine.activeAudioTrackIndex, let track = engine.audioTracks.first(where: { $0.id == index }) {
            parts.append("audio=\(track.codec) \(track.channelLayout ?? "\(track.channels)ch") \(track.sampleRate)Hz "
                         + "\(track.bitrate / 1000)kbps dtsx=\(track.isDTSX) delivery=\(engine.audioDelivery)")
        }
        parts.append("audioTracks=\(engine.audioTracks.count) subtitleTracks=\(engine.subtitleTracks.count)")
        parts.append("objectAudio=\(engine.loadedOptionsObjectAudioActive)")
        return parts.joined(separator: " ")
    }

    /// How it's doing, every few seconds while a stream is open.
    func statsSnapshot() -> String? {
        guard let engine else { return nil }
        let t = engine.liveTelemetry
        let c = engine.clock
        var parts = ["phase=\(phase)", "engine=\(engine.playbackPhase)"]
        if let v = t?.instantBitrateMbps { parts.append(String(format: "bitrate=%.2fMbps", v)) }
        if let v = t?.networkThroughputMbps { parts.append(String(format: "throughput=%.2fMbps", v)) }
        if let v = t?.forwardBufferSeconds { parts.append(String(format: "buffer=%.2fs", v)) }
        if let v = t?.droppedFrameCount { parts.append("dropped=\(v)") }
        if let v = t?.observedFps { parts.append(String(format: "observedFps=%.2f", v)) }
        if let v = t?.averageBitrateMbps { parts.append(String(format: "avgBitrate=%.2fMbps", v)) }
        if let v = t?.avSyncGapMs { parts.append(String(format: "avSync=%.0fms", v)) }
        if let v = t?.displayCushionSeconds { parts.append(String(format: "displayCushion=%.2fs", v)) }
        if let v = t?.accumulatedFrameDelaySeconds { parts.append(String(format: "frameDelay=%.3fs", v)) }
        if let v = t?.readerWindowAheadBytes { parts.append("readerAhead=\(v / 1024)KB") }
        if let v = t?.cachedBytes { parts.append("cached=\(v / 1024)KB") }
        if let t {
            parts.append("producerRestarts=\(t.producerRestartCount) serverRequests=\(t.serverRequestCount) "
                         + "demuxed=\(t.demuxerBytesFetched / 1024)KB rss=\(t.rssMb)MB")
        }
        switch mode {
        case .live: parts.append(String(format: "behindLive=%.1fs", c.behindLiveSeconds))
        case .catchUp: parts.append(String(format: "position=%.1fs", catchUpPosition))
        }
        parts.append(String(format: "t=%.2f", c.currentTime))
        parts.append("reconnects=\(reconnects)")
        return parts.joined(separator: " ")
    }

    func errorSnapshot() -> String {
        guard let info = engine?.errorInfo else { return "none" }
        return String(describing: info)
    }
}
#endif
