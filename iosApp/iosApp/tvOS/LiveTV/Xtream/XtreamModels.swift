#if os(tvOS)
import Foundation

// Xtream Codes panels disagree on JSON types: the same field arrives as a
// number on one server, a string on another and null on a third. Every model
// here decodes only the fields Live TV uses, and tolerates all three shapes.

/// A JSON value read as text whatever its type.
struct XtreamLossyString: Decodable, Sendable {
    let value: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int64.self) { value = String(i) }
        else if let d = try? c.decode(Double.self) { value = String(d) }
        else if let b = try? c.decode(Bool.self) { value = b ? "1" : "0" }
        else { value = nil }
    }
}

/// A JSON value read as an integer whatever its type ("12", 12, 12.0, true).
struct XtreamLossyInt: Decodable, Sendable {
    let value: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = nil }
        else if let i = try? c.decode(Int.self) { value = i }
        else if let d = try? c.decode(Double.self) { value = d.isFinite ? Int(d) : nil }
        else if let s = try? c.decode(String.self) {
            let t = s.trimmingCharacters(in: .whitespaces)
            value = Int(t) ?? Double(t).flatMap { $0.isFinite ? Int($0) : nil }
        } else if let b = try? c.decode(Bool.self) { value = b ? 1 : 0 }
        else { value = nil }
    }
}

/// One array element that decodes to nil instead of failing the array, so a
/// single malformed channel can't discard a provider's whole lineup.
struct XtreamLossyElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private extension KeyedDecodingContainer {
    func lossyString(_ key: Key) -> String? {
        let decoded: XtreamLossyString? = try? decodeIfPresent(XtreamLossyString.self, forKey: key)
        return decoded?.value
    }

    func lossyInt(_ key: Key) -> Int? {
        let decoded: XtreamLossyInt? = try? decodeIfPresent(XtreamLossyInt.self, forKey: key)
        return decoded?.value
    }
}

/// `player_api.php` without an action.
struct XtreamAccountInfo: Decodable, Sendable, Equatable {
    struct UserInfo: Sendable, Equatable {
        /// 0 when the panel rejected the login.
        var auth: Int?
        /// "Active", "Banned", "Disabled", "Expired".
        var status: String?
        var expiresAt: Date?
        var isTrial: Bool
        var activeConnections: Int?
        var maxConnections: Int?
    }

    struct ServerInfo: Sendable, Equatable {
        var timeZoneIdentifier: String?
        /// The provider's clock when it answered.
        var timestampNow: Date?
    }

    var userInfo: UserInfo
    var serverInfo: ServerInfo

    var isAuthenticated: Bool {
        userInfo.auth != 0 && (userInfo.status?.lowercased() ?? "active") == "active"
    }

    /// The provider's zone for catch-up URLs. Falls back to UTC.
    var serverTimeZone: TimeZone {
        serverInfo.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "UTC")!
    }

    private enum Keys: String, CodingKey { case user_info, server_info }
    private enum UserKeys: String, CodingKey {
        case auth, status, exp_date, is_trial, active_cons, max_connections
    }
    private enum ServerKeys: String, CodingKey { case timezone, timestamp_now }

    init(userInfo: UserInfo, serverInfo: ServerInfo) {
        self.userInfo = userInfo
        self.serverInfo = serverInfo
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        let user = try root.nestedContainer(keyedBy: UserKeys.self, forKey: .user_info)
        let expiry = user.lossyInt(.exp_date).flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        userInfo = UserInfo(
            auth: user.lossyInt(.auth),
            status: user.lossyString(.status),
            expiresAt: expiry,
            isTrial: (user.lossyInt(.is_trial) ?? 0) != 0,
            activeConnections: user.lossyInt(.active_cons),
            maxConnections: user.lossyInt(.max_connections)
        )
        if let server = try? root.nestedContainer(keyedBy: ServerKeys.self, forKey: .server_info) {
            serverInfo = ServerInfo(
                timeZoneIdentifier: server.lossyString(.timezone),
                timestampNow: server.lossyInt(.timestamp_now).map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        } else {
            serverInfo = ServerInfo()
        }
    }
}

/// One entry of `get_live_categories`.
struct XtreamCategory: Decodable, Sendable, Equatable {
    var id: String
    var name: String

    private enum Keys: String, CodingKey { case category_id, category_name }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let id = c.lossyString(.category_id) else {
            throw DecodingError.dataCorruptedError(forKey: .category_id, in: c, debugDescription: "missing category_id")
        }
        self.id = id
        name = c.lossyString(.category_name) ?? ""
    }
}

/// One entry of `get_live_streams`, cut down to what Live TV shows. A large
/// provider returns tens of thousands of these.
struct XtreamLiveStream: Decodable, Sendable, Equatable {
    var streamID: Int
    var number: Int
    var name: String
    var iconURL: String?
    /// The XMLTV `<channel id>` this channel's listings use.
    var epgChannelID: String?
    var categoryID: String?
    var hasArchive: Bool
    var archiveDays: Int
    var isAdult: Bool

    private enum Keys: String, CodingKey {
        case num, name, stream_id, stream_icon, epg_channel_id, category_id, tv_archive, tv_archive_duration, is_adult
    }

    init(
        streamID: Int, number: Int, name: String, iconURL: String? = nil, epgChannelID: String? = nil,
        categoryID: String? = nil, hasArchive: Bool = false, archiveDays: Int = 0, isAdult: Bool = false
    ) {
        self.streamID = streamID
        self.number = number
        self.name = name
        self.iconURL = iconURL
        self.epgChannelID = epgChannelID
        self.categoryID = categoryID
        self.hasArchive = hasArchive
        self.archiveDays = archiveDays
        self.isAdult = isAdult
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard let id = c.lossyInt(.stream_id) else {
            throw DecodingError.dataCorruptedError(forKey: .stream_id, in: c, debugDescription: "missing stream_id")
        }
        streamID = id
        number = c.lossyInt(.num) ?? 0
        name = (c.lossyString(.name) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        iconURL = c.lossyString(.stream_icon).flatMap { $0.isEmpty ? nil : $0 }
        epgChannelID = c.lossyString(.epg_channel_id).flatMap {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        categoryID = c.lossyString(.category_id)
        hasArchive = (c.lossyInt(.tv_archive) ?? 0) == 1
        archiveDays = c.lossyInt(.tv_archive_duration) ?? 0
        isAdult = (c.lossyInt(.is_adult) ?? 0) == 1
    }
}

/// `get_short_epg` / `get_simple_data_table`. Titles and descriptions are
/// base64; times are Unix timestamps.
struct XtreamShortEPG: Decodable, Sendable {
    struct Listing: Sendable, Equatable {
        var start: Date
        var stop: Date
        var title: String
        var description: String?
        var hasArchive: Bool
    }

    var listings: [Listing]

    private enum Keys: String, CodingKey { case epg_listings }
    private enum ListingKeys: String, CodingKey {
        case title, description, start_timestamp, stop_timestamp, has_archive
    }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        var result: [Listing] = []
        if var array = try? root.nestedUnkeyedContainer(forKey: .epg_listings) {
            while !array.isAtEnd {
                guard let item = try? array.nestedContainer(keyedBy: ListingKeys.self) else {
                    _ = try? array.decode(XtreamLossyString.self)
                    continue
                }
                guard let start = item.lossyInt(.start_timestamp),
                      let stop = item.lossyInt(.stop_timestamp), stop > start
                else { continue }
                result.append(Listing(
                    start: Date(timeIntervalSince1970: TimeInterval(start)),
                    stop: Date(timeIntervalSince1970: TimeInterval(stop)),
                    title: Self.base64Text(item.lossyString(.title)) ?? "",
                    description: Self.base64Text(item.lossyString(.description)),
                    hasArchive: (item.lossyInt(.has_archive) ?? 0) == 1
                ))
            }
        }
        listings = result
    }

    /// Decodes base64 text, falling back to the raw value for panels that
    /// send plain text.
    static func base64Text(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if let data = Data(base64Encoded: raw), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return raw
    }
}
#endif
