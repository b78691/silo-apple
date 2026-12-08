#if os(tvOS)
import Nuke
import NukeUI
import SwiftUI

/// Channel logos (`stream_icon`): fetched lazily for rows on screen, at most
/// four at a time, de-duplicated, decoded at the tile's 4K pixel size and
/// cached on disk for days, so they are not downloaded again each launch.
enum LiveTVImages {
    static let pipeline: ImagePipeline = ImagePipeline { config in
        config.dataLoader = {
            let session = URLSessionConfiguration.default
            session.urlCache = nil
            session.httpMaximumConnectionsPerHost = 2
            return DataLoader(configuration: session)
        }()
        let memory = ImageCache()
        memory.costLimit = 24 * 1024 * 1024
        memory.countLimit = 400
        config.imageCache = memory
        if let disk = try? DataCache(name: "org.silo.livetv.logos") {
            disk.sizeLimit = 150 * 1024 * 1024
            config.dataCache = disk
        }
        config.dataLoadingQueue.maxConcurrentOperationCount = 4
        config.isTaskCoalescingEnabled = true
        config.isRateLimiterEnabled = true
    }

    /// A request decoded for a `side`-point square tile at the screen's
    /// scale (56 pt → 112 px on Apple TV 4K).
    static func request(_ url: URL, side: CGFloat) -> ImageRequest {
        ImageRequest(
            url: url,
            processors: [ImageProcessors.Resize(size: CGSize(width: side, height: side), unit: .points,
                                                contentMode: .aspectFit, upscale: false)]
        )
    }
}

/// A rounded channel tile: the logo when the provider has one, otherwise the
/// channel's short name on a tint, as in the designs.
struct LiveTVChannelLogo: View {
    var channel: LiveTVChannel
    var side: CGFloat = LiveTVTokens.Guide.logoTile
    var cornerRadius: CGFloat = 12
    var monoSize: CGFloat = 15

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LiveTVChannelStyle.tint(for: channel))
            if let url = channel.iconURL.flatMap(URL.init(string:)), url.scheme?.hasPrefix("http") == true {
                LazyImage(request: LiveTVImages.request(url, side: side - 8)) { state in
                    if let image = state.image {
                        image.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .padding(4)
                    } else {
                        mono
                    }
                }
                .pipeline(LiveTVImages.pipeline)
                .priority(.normal)
            } else {
                mono
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    private var mono: some View {
        Text(LiveTVChannelStyle.mono(for: channel))
            .font(.liveTV(monoSize, .heavy))
            .tracking(0.3)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
    }
}

/// Tints and short names for channels without logos (and the hero glow).
enum LiveTVChannelStyle {
    /// The design's channel tints, picked by stream id so a channel keeps its colour.
    static let palette = ["#2a5b8c", "#2f6b52", "#5a3d7a", "#7a2e35", "#1f4f7a", "#6b4a2a", "#2d6a6a", "#4f7a2a", "#8a2a2a"]

    /// Demo data sets exact tints per channel.
    nonisolated(unsafe) static var overrides: [Int: String] = [:]
    nonisolated(unsafe) static var monoOverrides: [Int: String] = [:]

    static func tintHex(for channel: LiveTVChannel) -> String {
        overrides[channel.streamID] ?? palette[abs(channel.streamID) % palette.count]
    }

    static func tint(for channel: LiveTVChannel) -> Color {
        Color(liveTVHex: tintHex(for: channel))
    }

    /// "BBC One HD" → "BBC", "Channel 4" → "C4".
    static func mono(for channel: LiveTVChannel) -> String {
        if let mono = monoOverrides[channel.streamID] { return mono }
        let words = LiveTVChannelStyle.displayName(channel.name).split(separator: " ")
        if words.count >= 2, let last = words.last, last.allSatisfy(\.isNumber) {
            return String(words[0].prefix(1) + last).uppercased()
        }
        return String(words.first?.prefix(4) ?? "TV").uppercased()
    }

    /// The name without provider prefixes ("UK: ", "UK | ") or quality tags.
    static func displayName(_ name: String) -> String {
        var text = name
        if let range = text.range(of: #"^[A-Z]{2,3}\s*[:|\-]\s*"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        text = text.replacingOccurrences(of: #"\s+(FHD|UHD|HD|SD|4K|HEVC)$"#, with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// A quality badge from the channel name ("HD", "4K"), when it has one.
    static func qualityBadge(_ name: String) -> String? {
        let upper = name.uppercased()
        for tag in ["UHD", "4K", "FHD", "HD", "SD"] where upper.range(of: #"\b\#(tag)\b"#, options: .regularExpression) != nil {
            return tag == "FHD" ? "HD" : (tag == "UHD" ? "4K" : tag)
        }
        return nil
    }
}
#endif
