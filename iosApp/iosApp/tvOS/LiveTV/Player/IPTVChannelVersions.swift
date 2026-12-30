#if os(tvOS)
import Foundation

/// The picture quality a channel's name promises. Ordered, best last.
enum IPTVChannelQuality: Int, Comparable, Sendable {
    case sd = 1, hd = 3, fhd = 4, uhd = 5, uhd8K = 6

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .sd: return "SD"
        case .hd: return "HD"
        case .fhd: return "FHD"
        case .uhd: return "4K"
        case .uhd8K: return "8K"
        }
    }
}

/// Another copy of a channel: the same one in a different quality, or from
/// another of the user's providers.
struct IPTVChannelVersion: Identifiable, Equatable, Sendable {
    var channel: IPTVChannel
    var quality: IPTVChannelQuality?
    /// Set when it comes from another account than the channel it stands in for.
    var providerName: String?
    /// The names say it is the same channel. Otherwise only the shared guide
    /// does ("BBC One" and "BBC One Scotland"): offered, never switched to.
    var isExact: Bool

    var id: String { Self.id(channel) }

    static func id(_ channel: IPTVChannel) -> String { "\(channel.accountID)#\(channel.streamID)" }
}

/// Finds the other versions of a channel in the cached channel lists, always
/// within the channel's own category (the owner's rule).
/// Nothing here reaches a provider.
enum IPTVChannelVersions {
    /// A channel to compare, under the provider's own name (the user's
    /// renames would hide what it is).
    struct Candidate: Sendable {
        var channel: IPTVChannel
        var providerChannelName: String
        var group: String?
        var accountName: String
    }

    /// What a provider's name says: "UK| BBC ONE FHD (Backup)" is
    /// region "UK", words ["BBC", "1"], quality FHD.
    struct Name: Equatable {
        var region: String?
        var words: [String]
        var quality: IPTVChannelQuality?

        /// "5" or "24" alone is too little to tell channels apart by.
        var isDistinctive: Bool { words.contains { $0.count > 1 && $0.contains(where: \.isLetter) } }
        /// "+1" channels show something else: never a version of the main one.
        var timeShift: [String] { words.filter { $0.hasPrefix("+") } }
    }

    // MARK: Reading names

    private static let qualities: [String: IPTVChannelQuality] = [
        "8K": .uhd8K, "4320P": .uhd8K,
        "4K": .uhd, "UHD": .uhd, "2160P": .uhd, "3840P": .uhd,
        "FHD": .fhd, "1080P": .fhd, "1080I": .fhd,
        "HD": .hd, "720P": .hd,
        "SD": .sd, "576P": .sd, "576I": .sd, "480P": .sd, "480I": .sd,
    ]
    /// Words about the stream, not the channel.
    private static let noise: Set<String> = [
        "HEVC", "H265", "H264", "X265", "X264", "AVC", "RAW", "HQ", "LQ", "HDR", "HDR10", "HLG",
        "25FPS", "30FPS", "50FPS", "60FPS", "FPS", "VIP", "BACKUP", "BKP", "ALT",
    ]
    private static let numberWords = ["ONE": "1", "TWO": "2", "THREE": "3", "FOUR": "4", "FIVE": "5"]
    private static let regionAliases = ["GB": "UK", "USA": "US"]
    /// "UK: ", "UK| ", "[UK] ", "|UK| ", "UK - ".
    private static let prefix = try! NSRegularExpression(pattern: #"^[\s\[(|]*([A-Z]{2,3})\s*[:|\-\])▎┃│•★]+\s*"#)

    static func parse(_ name: String, group: String? = nil) -> Name {
        // Compatibility mapping turns the small-capital tags providers like
        // (ᴴᴰ, ⁴ᴷ, ᴿᴬᵂ) into plain letters.
        let text = plain(name)
        let quality = tokens(text).compactMap { qualities[$0] }.max()
        let (ownRegion, rest) = takeRegion(text)
        let words = tokens(rest)
            .filter { qualities[$0] == nil && !noise.contains($0) }
            .map { numberWords[$0] ?? $0 }
        return Name(region: ownRegion ?? group.flatMap { takeRegion(plain($0)).region }, words: words, quality: quality)
    }

    private static func plain(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.uppercased().replacingOccurrences(of: "H.26", with: "H26")
    }

    private static func takeRegion(_ text: String) -> (region: String?, rest: String) {
        var rest = text
        while let match = prefix.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
              let whole = Range(match.range, in: rest), let code = Range(match.range(at: 1), in: rest) {
            let found = String(rest[code])
            rest.removeSubrange(whole)
            // "UHD| UK| Sky News": a tag, not a country; look behind it.
            if qualities[found] != nil || noise.contains(found) { continue }
            return (regionAliases[found] ?? found, rest)
        }
        return (nil, rest)
    }

    private static func tokens(_ text: String) -> [String] {
        // "Channel 4+1" and "Channel 4 +1" are the same words.
        text.replacingOccurrences(of: "+", with: " +")
            .split { !($0.isLetter || $0.isNumber || $0 == "+" || $0 == "&") }
            .map(String.init)
    }

    // MARK: Matching

    /// More channels than this on one guide id: a placeholder id, not a channel.
    static let sharedGuideLimit = 12

    /// The other versions of `channel` in its category, the best first: the
    /// same channel by name before a relative, its own provider before others,
    /// then quality.
    static func find(for channel: IPTVChannel, among candidates: [Candidate]) -> [IPTVChannelVersion] {
        let ownID = IPTVChannelVersion.id(channel)
        let own = candidates.first { IPTVChannelVersion.id($0.channel) == ownID }
        let wanted = parse(own?.providerChannelName ?? channel.name, group: own?.group)
        guard !wanted.words.isEmpty else { return [] }
        let categoryID = own?.channel.categoryID ?? channel.categoryID
        let categoryName = own?.group.flatMap(normalisedCategory)
        var guideID = channel.epgChannelID.flatMap(normalisedGuideID)
        if let id = guideID,
           candidates.lazy.filter({ $0.channel.epgChannelID.flatMap(normalisedGuideID) == id }).count > sharedGuideLimit {
            guideID = nil
        }
        // A cheap look first: a full read of 20,000 names takes a while.
        let hint = wanted.words.filter { word in word.count > 1 && word.allSatisfy(\.isLetter) }.max { $0.count < $1.count }

        var found: [(offset: Int, version: IPTVChannelVersion)] = []
        for (offset, candidate) in candidates.enumerated() where IPTVChannelVersion.id(candidate.channel) != ownID {
            let elsewhere = candidate.channel.accountID != channel.accountID
            if elsewhere {
                // Category ids mean nothing across providers: the names decide.
                guard let categoryName, candidate.group.flatMap(normalisedCategory) == categoryName else { continue }
            } else if candidate.channel.categoryID != categoryID {
                continue
            }
            let sameGuide = guideID != nil && candidate.channel.epgChannelID.flatMap(normalisedGuideID) == guideID
            if !sameGuide {
                guard wanted.isDistinctive else { continue }
                if let hint, candidate.providerChannelName.range(of: hint, options: .caseInsensitive) == nil { continue }
            }
            let name = parse(candidate.providerChannelName, group: candidate.group)
            guard let isExact = match(wanted, name, sameGuide: sameGuide) else { continue }
            found.append((offset, IPTVChannelVersion(channel: candidate.channel, quality: name.quality,
                                                     providerName: elsewhere ? candidate.accountName : nil,
                                                     isExact: isExact)))
        }
        return found.sorted { a, b in
            if a.version.isExact != b.version.isExact { return a.version.isExact }
            let aHere = a.version.providerName == nil, bHere = b.version.providerName == nil
            if aHere != bHere { return aHere }
            // A name with no quality sits between SD and HD.
            let aQuality = a.version.quality?.rawValue ?? 2, bQuality = b.version.quality?.rawValue ?? 2
            return aQuality != bQuality ? aQuality > bQuality : a.offset < b.offset
        }.map(\.version)
    }

    /// Nil: another channel. True: the same one by name. False: a close
    /// relative on the same guide.
    static func match(_ a: Name, _ b: Name, sameGuide: Bool) -> Bool? {
        guard a.timeShift == b.timeShift else { return nil }
        if a.region != b.region {
            // One name without a country: only the guide can settle it.
            guard sameGuide, a.region == nil || b.region == nil else { return nil }
        }
        if a.words == b.words { return a.isDistinctive || sameGuide ? true : nil }
        guard sameGuide, !a.words.isEmpty, !b.words.isEmpty else { return nil }
        let (short, long) = a.words.count < b.words.count ? (a.words, b.words) : (b.words, a.words)
        // "Sky Sports" and "Sky Sports 2" are two channels.
        guard long.starts(with: short), !long.dropFirst(short.count).contains(where: { $0.contains(where: \.isNumber) })
        else { return nil }
        return false
    }

    private static func normalisedGuideID(_ id: String) -> String? {
        let id = id.trimmingCharacters(in: .whitespaces).lowercased()
        return id.isEmpty ? nil : id
    }

    private static func normalisedCategory(_ name: String) -> String? {
        let name = plain(name).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// The other versions of `channel` on all of the user's accounts, read
    /// from the cache. Locked and hidden channels are left out.
    static func others(for channel: IPTVChannel, accounts: [LiveTVAccount] = LiveTVAccountStore.shared.accounts) async
        -> [IPTVChannelVersion] {
        var candidates: [Candidate] = []
        for account in accounts {
            candidates += await LiveTVStoreGuideSource(accountID: account.id).versionCandidates(accountName: account.name)
        }
        guard !Task.isCancelled else { return [] }
        return find(for: channel, among: candidates)
    }
}

/// The channels of one category, to pick another from when a channel fails.
struct IPTVCategoryChannels: Equatable, Sendable {
    var name: String
    var channels: [IPTVChannel]

    /// The category `channel` is in, as the guide shows it. Nil when it is
    /// locked or hidden, or holds no other channel.
    static func load(for channel: IPTVChannel, from source: LiveTVStoreGuideSource) async -> IPTVCategoryChannels? {
        guard let id = channel.categoryID,
              let category = await source.categories().first(where: { $0.kind == .provider(id) }), !category.isLocked
        else { return nil }
        let channels = await source.channels(in: category)
        guard channels.contains(where: { $0.streamID != channel.streamID }) else { return nil }
        return IPTVCategoryChannels(name: category.name, channels: channels)
    }
}

/// Which versions stand in for a channel that failed.
enum IPTVBackupRules {
    /// A version that failed this recently isn't offered again.
    static let failureMemory: TimeInterval = 10 * 60
    /// The player switches by itself at most this often in that time; after
    /// that it says what is wrong and leaves the choice to the viewer.
    static let automaticSwitches = 2

    /// Versions worth offering. When the whole account is the problem (login,
    /// connection limit, provider down) only another provider can help.
    static func offered(_ versions: [IPTVChannelVersion], after kind: LivePlaybackProblem.Kind) -> [IPTVChannelVersion] {
        switch kind {
        case .notFound, .providerError, .notVideo, .noData, .playerFailed, .refused: return versions
        case .rateLimited, .unreachable, .certificate, .connectionLimit, .loginRejected, .accountExpired, .accountDisabled:
            return versions.filter { $0.providerName != nil }
        case .noAccount: return []
        }
    }

    /// Whether the category's other channels are worth offering: not when the
    /// whole account is the problem, which would fail them all.
    static func offersCategory(after kind: LivePlaybackProblem.Kind) -> Bool {
        switch kind {
        case .notFound, .providerError, .notVideo, .noData, .playerFailed, .refused: return true
        case .rateLimited, .unreachable, .certificate, .connectionLimit, .loginRejected, .accountExpired, .accountDisabled,
             .noAccount: return false
        }
    }

    /// The version to switch to without asking (Settings › Playback, off
    /// unless the user turns it on): only when this one stream is
    /// at fault, only to the same channel by name, and only a few times.
    static func automatic(_ offered: [IPTVChannelVersion], after kind: LivePlaybackProblem.Kind, failures: Int) -> IPTVChannelVersion? {
        guard failures <= automaticSwitches else { return nil }
        switch kind {
        case .notFound, .providerError, .notVideo, .noData, .playerFailed: return offered.first(where: \.isExact)
        default: return nil
        }
    }

    /// The buttons on the player: at most two, no two reading the same.
    static func buttons(_ offered: [IPTVChannelVersion], playing: IPTVChannelQuality?) -> [IPTVChannelVersion] {
        var titles = Set<String>()
        return Array(offered.filter { titles.insert(title($0, playing: playing)).inserted }.prefix(2))
    }

    static func title(_ version: IPTVChannelVersion, playing: IPTVChannelQuality?) -> String {
        if let provider = version.providerName {
            return LiveTVText.string("livetv.backup.tryProvider", "Try on \(provider)")
        }
        guard let quality = version.quality else {
            return LiveTVText.string("livetv.backup.tryAnother", "Try another version")
        }
        if quality == playing {
            return LiveTVText.string("livetv.backup.tryAnotherQuality", "Try another \(quality.label) version")
        }
        return LiveTVText.string("livetv.backup.tryQuality", "Try \(quality.label) version")
    }

    /// Up and Down go on from where the failed channel was: the version
    /// playing takes its place, unless the list already has it.
    static func lineup(_ lineup: [IPTVChannel], replacing failed: IPTVChannel, with version: IPTVChannel) -> [IPTVChannel] {
        func index(_ channel: IPTVChannel) -> Int? {
            lineup.firstIndex { IPTVChannelVersion.id($0) == IPTVChannelVersion.id(channel) }
        }
        guard index(version) == nil, let place = index(failed) else { return lineup }
        var result = lineup
        result[place] = version
        return result
    }
}

/// "BBC One FHD isn't playing. Trying BBC One HD…"
struct IPTVBackupNotice: Equatable {
    var id = UUID()
    var text: String

    init(failed: IPTVChannel, version: IPTVChannelVersion) {
        let to = [version.channel.name, version.providerName].compactMap { $0 }.joined(separator: " · ")
        text = LiveTVText.string("livetv.backup.notice", "\(failed.name) isn't playing. Trying \(to)…")
    }
}
#endif
