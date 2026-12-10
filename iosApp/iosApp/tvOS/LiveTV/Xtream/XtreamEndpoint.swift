#if os(tvOS)
import Foundation

/// Where an Xtream Codes account lives and how it signs in. The password is
/// held only in memory here; at rest it lives in the Keychain
/// (`LiveTVKeychain`).
struct XtreamCredentials: Equatable, Sendable {
    /// Scheme, host and optional port, e.g. `http://line.provider.tv:8080`.
    /// Any path, query or fragment the user typed is dropped.
    let server: URL
    let username: String
    let password: String

    init?(server: String, username: String, password: String) {
        var text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              !username.isEmpty, !password.isEmpty
        else { return nil }
        components.scheme = scheme
        components.path = ""
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        guard let url = components.url else { return nil }
        self.server = url
        self.username = username
        self.password = password
    }
}

/// The container a live channel is requested in.
enum XtreamLiveFormat: String, CaseIterable, Sendable {
    case hls = "m3u8"
    case mpegTS = "ts"
}

/// Every request Silo may make to an Xtream Codes provider.
///
/// Closed on purpose: Live TV must never reach the provider's movies or
/// series, so there is no case that could build `get_vod_*`, `get_series*`,
/// `/movie/` or `/series/`. Adding one is a deliberate change that
/// `XtreamEndpointTests.testNoVODCanBeExpressed` rejects.
enum XtreamEndpoint: Equatable, Sendable {
    /// `player_api.php` with no action: `user_info` and `server_info`.
    case accountInfo
    case liveCategories
    /// All live channels in one response (`categoryID == nil`), or one
    /// category's. The sync only ever asks for all of them at once.
    case liveStreams(categoryID: String?)
    /// Per-channel listings: a fallback for channels the XMLTV guide misses.
    case shortEPG(streamID: Int, limit: Int?)
    /// Per-channel listings including archived programmes (catch-up).
    case simpleDataTable(streamID: Int)
    /// The full XMLTV guide.
    case xmltv
    case liveStream(streamID: Int, format: XtreamLiveFormat)
    /// A catch-up recording. `start` is written in the provider's own time
    /// zone, which is what Xtream servers expect. MPEG-TS by default; some
    /// panels serve their archive only as HLS.
    case timeshift(streamID: Int, start: Date, durationMinutes: Int, serverTimeZone: TimeZone,
                   format: XtreamLiveFormat = .mpegTS)

    /// The `action=` values this enum can produce. Used by tests.
    static let allowedActions: Set<String> = [
        "get_live_categories", "get_live_streams", "get_short_epg", "get_simple_data_table",
    ]

    /// Short name for logs and the request counter. Never contains credentials.
    var logName: String {
        switch self {
        case .accountInfo: return "player_api"
        case .liveCategories: return "get_live_categories"
        case .liveStreams(let id): return id == nil ? "get_live_streams" : "get_live_streams(category)"
        case .shortEPG: return "get_short_epg"
        case .simpleDataTable: return "get_simple_data_table"
        case .xmltv: return "xmltv.php"
        case .liveStream(_, let format): return "live.\(format.rawValue)"
        case .timeshift: return "timeshift"
        }
    }

    /// Whether this is a playback URL (handed to the player) rather than an
    /// API call the client makes itself.
    var isStream: Bool {
        switch self {
        case .liveStream, .timeshift: return true
        default: return false
        }
    }

    func url(for credentials: XtreamCredentials) -> URL {
        var components = URLComponents(url: credentials.server, resolvingAgainstBaseURL: false)!
        let user = credentials.username
        let pass = credentials.password
        func query(_ action: String?, _ extra: [URLQueryItem] = []) -> [URLQueryItem] {
            var items = [URLQueryItem(name: "username", value: user), URLQueryItem(name: "password", value: pass)]
            if let action { items.append(URLQueryItem(name: "action", value: action)) }
            return items + extra
        }
        switch self {
        case .accountInfo:
            components.path = "/player_api.php"
            components.queryItems = query(nil)
        case .liveCategories:
            components.path = "/player_api.php"
            components.queryItems = query("get_live_categories")
        case .liveStreams(let categoryID):
            components.path = "/player_api.php"
            components.queryItems = query(
                "get_live_streams",
                categoryID.map { [URLQueryItem(name: "category_id", value: $0)] } ?? []
            )
        case .shortEPG(let streamID, let limit):
            components.path = "/player_api.php"
            var extra = [URLQueryItem(name: "stream_id", value: String(streamID))]
            if let limit { extra.append(URLQueryItem(name: "limit", value: String(limit))) }
            components.queryItems = query("get_short_epg", extra)
        case .simpleDataTable(let streamID):
            components.path = "/player_api.php"
            components.queryItems = query(
                "get_simple_data_table",
                [URLQueryItem(name: "stream_id", value: String(streamID))]
            )
        case .xmltv:
            components.path = "/xmltv.php"
            components.queryItems = query(nil)
        case .liveStream(let streamID, let format):
            components.percentEncodedPath = "/live/" + Self.pathSegment(user) + "/" + Self.pathSegment(pass)
                + "/\(streamID).\(format.rawValue)"
        case .timeshift(let streamID, let start, let duration, let zone, let format):
            components.percentEncodedPath = "/timeshift/" + Self.pathSegment(user) + "/" + Self.pathSegment(pass)
                + "/\(max(duration, 1))/" + Self.timeshiftStamp(start, in: zone) + "/\(streamID).\(format.rawValue)"
        }
        // `+` in a query value is read as a space by PHP; encode it.
        if let encoded = components.percentEncodedQuery {
            components.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    /// `YYYY-MM-DD:HH-MM` in the provider's time zone.
    static func timeshiftStamp(_ date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(
            format: "%04d-%02d-%02d:%02d-%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0
        )
    }

    private static let pathAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#;+")
        return set
    }()

    private static func pathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? value
    }
}
#endif
