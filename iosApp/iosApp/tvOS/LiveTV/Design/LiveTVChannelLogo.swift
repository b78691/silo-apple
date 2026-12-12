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
            let loader = DataLoader(configuration: session)
            // Logo downloads go in the on-device network log too.
            loader.delegate = LiveTVNetworkObserver.images
            return loader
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
    /// "Show channel logos"; off draws the short name on the tint.
    var showsLogo: Bool = LiveTVSettings.shared.showChannelLogos
    /// The player's logo: loaded as soon as the tile exists and kept, even
    /// while the controls are faded out, with one retry. Guide rows use the
    /// lazy loader, which stops for rows scrolled away.
    var holdsImage = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(LiveTVChannelStyle.tint(for: channel))
            if showsLogo, holdsImage, let url = logoURL {
                LiveTVHeldLogo(url: url, side: side - 8) { mono }
            } else if showsLogo, let url = logoURL {
                // Fades in when it arrives (instantly from the memory cache).
                LazyImage(request: LiveTVImages.request(url, side: side - 8),
                          transaction: Transaction(animation: LiveTVTokens.crossfade)) { state in
                    if let image = state.image {
                        image.resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                            .padding(4)
                    } else {
                        mono
                    }
                }
                .pipeline(LiveTVImages.pipeline)
                .priority(.normal)
                // A row scrolled away stops downloading its logo.
                .onDisappear(.cancel)
            } else {
                mono
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    /// The provider's logo address, trimmed; only http(s).
    private var logoURL: URL? {
        guard let text = channel.iconURL?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text) ?? text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                  .flatMap(URL.init(string:)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        return url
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

/// A logo loaded once the view exists and kept while it does (opacity 0
/// included), from the shared logo cache, with one retry after a failure.
struct LiveTVHeldLogo<Placeholder: View>: View {
    var url: URL
    var side: CGFloat
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(4)
            } else {
                placeholder()
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        let request = LiveTVImages.request(url, side: side)
        if let cached = LiveTVImages.pipeline.cache[request] {
            image = cached.image
            return
        }
        image = nil
        for attempt in 0..<2 {
            if let loaded = try? await LiveTVImages.pipeline.image(for: request) {
                withAnimation(LiveTVTokens.crossfade) { image = loaded }
                return
            }
            guard attempt == 0, !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}

/// Tints and short names for channels without logos (and the hero glow).
enum LiveTVChannelStyle {
    /// The design's channel tints, picked by stream id so a channel keeps its colour.
    static let palette = ["#2a5b8c", "#2f6b52", "#5a3d7a", "#7a2e35", "#1f4f7a", "#6b4a2a", "#2d6a6a", "#4f7a2a", "#8a2a2a"]

    private static let paletteColors = palette.map { Color(liveTVHex: $0) }

    /// Demo data sets exact tints per channel.
    nonisolated(unsafe) static var overrides: [Int: String] = [:]
    nonisolated(unsafe) static var monoOverrides: [Int: String] = [:]

    private static func paletteIndex(_ streamID: Int) -> Int {
        Int(UInt(bitPattern: streamID) % UInt(palette.count))
    }

    static func tintHex(for channel: LiveTVChannel) -> String {
        overrides[channel.streamID] ?? palette[paletteIndex(channel.streamID)]
    }

    static func tint(for channel: LiveTVChannel) -> Color {
        if let hex = overrides[channel.streamID] { return Color(liveTVHex: hex) }
        return paletteColors[paletteIndex(channel.streamID)]
    }

    /// "BBC One HD" → "BBC", "Channel 4" → "C4".
    static func mono(for channel: LiveTVChannel) -> String {
        if let mono = monoOverrides[channel.streamID] { return mono }
        return names.entry(for: channel.name).mono
    }

    /// The name without provider prefixes ("UK: ", "UK | ") or quality tags.
    static func displayName(_ name: String) -> String {
        names.entry(for: name).displayName
    }

    /// A quality badge from the channel name ("HD", "4K"), when it has one.
    static func qualityBadge(_ name: String) -> String? {
        names.entry(for: name).qualityBadge
    }

    // Every visible row asks for these on each redraw, so each name is
    // worked out once (regular expressions compiled once too) and cached.
    private static let names = LiveTVChannelNames()
}

/// Display forms of channel names, computed once per name.
final class LiveTVChannelNames: @unchecked Sendable {
    struct Entry {
        var displayName: String
        var mono: String
        var qualityBadge: String?
    }

    private let lock = NSLock()
    private var cache: [String: Entry] = [:]
    private let capacity = 20_000

    private static let prefix = try! NSRegularExpression(pattern: #"^[A-Z]{2,3}\s*[:|\-]\s*"#)
    private static let suffix = try! NSRegularExpression(pattern: #"\s+(FHD|UHD|HD|SD|4K|HEVC)$"#)
    private static let tags: [(NSRegularExpression, String)] = [("UHD", "4K"), ("4K", "4K"), ("FHD", "HD"), ("HD", "HD"), ("SD", "SD")]
        .map { (try! NSRegularExpression(pattern: #"\b\#($0.0)\b"#), $0.1) }

    func entry(for name: String) -> Entry {
        lock.lock()
        if let hit = cache[name] { lock.unlock(); return hit }
        lock.unlock()
        let entry = Self.make(name)
        lock.lock()
        if cache.count >= capacity { cache.removeAll(keepingCapacity: true) }
        cache[name] = entry
        lock.unlock()
        return entry
    }

    static func make(_ name: String) -> Entry {
        var text = name
        if let match = prefix.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range, in: text) {
            text.removeSubrange(range)
        }
        text = suffix.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        let displayName = text.trimmingCharacters(in: .whitespaces)

        let words = displayName.split(separator: " ")
        let mono: String
        if words.count >= 2, let last = words.last, last.allSatisfy(\.isNumber) {
            mono = String(words[0].prefix(1) + last).uppercased()
        } else {
            mono = String(words.first?.prefix(4) ?? "TV").uppercased()
        }

        let upper = name.uppercased()
        let range = NSRange(upper.startIndex..., in: upper)
        let badge = tags.first { $0.0.firstMatch(in: upper, range: range) != nil }?.1
        return Entry(displayName: displayName, mono: mono, qualityBadge: badge)
    }
}
#endif
