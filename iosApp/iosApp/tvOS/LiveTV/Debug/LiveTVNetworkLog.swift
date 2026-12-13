#if os(tvOS)
import Foundation
import UIKit

/// What Live TV had on screen when a request went out, so the log can show
/// calls made while nothing of Live TV was in use.
final class LiveTVActivity: @unchecked Sendable {
    static let shared = LiveTVActivity()

    enum Screen: String, CaseIterable, Sendable {
        /// The Live TV tab (guide, settings, add account).
        case tab
        case sportsHub = "sports"
        case player
        case matchStats = "stats"
    }

    private let lock = NSLock()
    private var counts: [Screen: Int] = [:]
    private var appActive = true
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
                self?.setAppActive(true)
            },
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
                self?.setAppActive(false)
            },
        ]
    }

    /// Counted, so two screens of one kind (a hub under a match) balance.
    func enter(_ screen: Screen) {
        lock.lock(); defer { lock.unlock() }
        counts[screen, default: 0] += 1
    }

    func leave(_ screen: Screen) {
        lock.lock(); defer { lock.unlock() }
        counts[screen] = max((counts[screen] ?? 0) - 1, 0)
    }

    private func setAppActive(_ active: Bool) {
        lock.lock(); defer { lock.unlock() }
        appActive = active
    }

    struct Snapshot: Sendable, Equatable {
        var screens: [Screen]
        var appActive: Bool

        /// Nothing of Live TV on screen, or the app not in front.
        var isUnattended: Bool { !appActive || screens.isEmpty }

        var label: String {
            let names = screens.map(\.rawValue)
            let base = names.isEmpty ? "outside Live TV" : names.joined(separator: "+")
            return appActive ? base : base + ", app in background"
        }
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(screens: Screen.allCases.filter { (counts[$0] ?? 0) > 0 }, appActive: appActive)
    }
}

/// One request, as logged: which service, which kind of call, never a full
/// address, a query, a host of your provider, a login or a key.
struct LiveTVNetworkEntry: Codable, Sendable, Equatable {
    var date: Date
    var service: String
    var endpoint: String
    /// HTTP status; nil when no answer came (offline, timeout, cancelled).
    var status: Int?
    var bytes: Int64
    var ms: Int
    /// What Live TV had on screen ("tab+player", "outside Live TV").
    var context: String
    /// Made with nothing of Live TV on screen, or the app in the background.
    var unattended: Bool

    var line: String {
        let time = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
        let flag = unattended ? " ⚠️" : ""
        return "\(time) \(service) \(endpoint) status=\(status.map(String.init) ?? "none") "
            + "bytes=\(bytes) ms=\(ms) on=\(context)\(flag)"
    }
}

/// Every request Live TV makes, kept on this Apple TV only (in Caches, so
/// it is never in a device backup). Small by design: at most 2,000 entries
/// (about 350 KB), and each one deletes itself after 24 hours.
///
/// Recorded from the URLSession of Live TV's API calls (provider, ESPN,
/// TheSportsDB, API-Sports) and of channel and team logos. Video streams go
/// through the player engine and are not API calls; they aren't listed.
final class LiveTVNetworkLog: @unchecked Sendable {
    static let shared = LiveTVNetworkLog()

    static let capacity = 2_000
    static let maxAge: TimeInterval = 86_400

    private let queue = DispatchQueue(label: "org.silo.livetv.networklog", qos: .utility)
    private let fileURL: URL?
    /// On `queue`.
    private var entries: [LiveTVNetworkEntry]?
    private var pendingWrite = false

    init(fileURL: URL? = LiveTVNetworkLog.defaultFile()) {
        self.fileURL = fileURL
    }

    static func defaultFile() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LiveTV", isDirectory: true)
            .appendingPathComponent("network-log.json")
    }

    func append(_ entry: LiveTVNetworkEntry) {
        queue.async {
            var list = self.loaded()
            list.append(entry)
            if list.count > Self.capacity { list.removeFirst(list.count - Self.capacity) }
            self.entries = list
            self.dropExpired(now: entry.date)
            self.scheduleWrite()
        }
    }

    /// Oldest first; nothing older than 24 hours.
    func all(now: Date = Date()) -> [LiveTVNetworkEntry] {
        queue.sync {
            if dropExpired(now: now) { write() }
            return loaded()
        }
    }

    /// Deletes entries older than 24 hours (Live TV opening calls this, so
    /// they go even when no new request comes).
    func prune(now: Date = Date()) {
        queue.async {
            if self.dropExpired(now: now) { self.write() }
        }
    }

    func clear() {
        queue.sync {
            entries = []
            write()
        }
    }

    /// The log as text, newest first, for Send to iPhone.
    func exportText(now: Date = Date()) -> String {
        let list = all()
        var lines = ["Silo Live TV network activity, exported \(now.formatted(.iso8601))",
                     "\(list.count) requests. ⚠️ = made with nothing of Live TV on screen or the app in the background.",
                     ""]
        lines += summary(list, since: now.addingTimeInterval(-86_400)).map { s in
            "last 24 h: \(s.service) \(s.total) requests, \(s.unattended) outside Live TV"
        }
        lines.append("")
        lines += list.reversed().map(\.line)
        return lines.joined(separator: "\n") + "\n"
    }

    struct ServiceSummary: Equatable {
        var service: String
        var total: Int
        var unattended: Int
    }

    func summary(_ list: [LiveTVNetworkEntry]? = nil, since: Date) -> [ServiceSummary] {
        let recent = (list ?? all()).filter { $0.date >= since }
        let grouped = Dictionary(grouping: recent, by: \.service)
        return grouped.map { service, entries in
            ServiceSummary(service: service, total: entries.count, unattended: entries.filter(\.unattended).count)
        }
        .sorted { $0.total > $1.total }
    }

    // MARK: File (on `queue`)

    private func loaded() -> [LiveTVNetworkEntry] {
        if let entries { return entries }
        var list: [LiveTVNetworkEntry] = []
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            list = (try? decoder.decode([LiveTVNetworkEntry].self, from: data)) ?? []
        }
        entries = list
        return list
    }

    /// Returns true when something was deleted.
    @discardableResult
    private func dropExpired(now: Date) -> Bool {
        let list = loaded()
        let oldest = now.addingTimeInterval(-Self.maxAge)
        guard let first = list.first, first.date < oldest else { return false }
        entries = list.filter { $0.date >= oldest }
        return true
    }

    /// Batches writes: a sync makes a few requests in a row, and scrolling
    /// the guide loads logos in bursts; each write re-encodes the whole log.
    private func scheduleWrite() {
        guard !pendingWrite else { return }
        pendingWrite = true
        queue.asyncAfter(deadline: .now() + 10) {
            self.pendingWrite = false
            self.write()
        }
    }

    private func write() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(entries ?? []) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Describing a request without its private parts

    /// The service and the kind of call. Provider hosts, logins, keys,
    /// queries and ids never leave this function.
    static func describe(_ url: URL, providerHosts: Set<String>, isImage: Bool) -> (service: String, endpoint: String) {
        let host = url.host?.lowercased() ?? ""
        let path = url.path

        if host.hasSuffix("espncdn.com") { return ("ESPN images", "team logo") }
        if isImage { return ("Channel logos", providerHosts.contains(host) ? "provider logo" : "logo") }
        if host.hasSuffix("espn.com") { return ("ESPN", redacted(path)) }
        if host.hasSuffix("thesportsdb.com") { return ("TheSportsDB", theSportsDBPath(path)) }
        if host.hasSuffix("api-sports.io") || host.hasSuffix("api-football.com") { return ("API-Sports", redacted(path)) }
        if providerHosts.contains(host) { return ("Provider", providerEndpoint(url)) }
        // Not a host Live TV knows: kept, so a surprise shows up, but only
        // the host (a redirect from your provider would also land here).
        return ("Other", host.isEmpty ? "unknown" : host)
    }

    static func providerEndpoint(_ url: URL) -> String {
        let path = url.path.lowercased()
        if path.hasPrefix("/live/") { return "live stream" }
        if path.hasPrefix("/timeshift/") || path.contains("timeshift") { return "catch-up" }
        if path.hasSuffix("xmltv.php") { return "xmltv" }
        if path.hasSuffix("player_api.php") {
            let action = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "action" }?.value
            // Only Live TV's own action names are written out.
            let known: Set<String> = ["get_live_categories", "get_live_streams", "get_short_epg", "get_simple_data_table"]
            guard let action else { return "account info" }
            return known.contains(action) ? action : "other action"
        }
        return "other"
    }

    /// TheSportsDB puts the key in the path (`/api/v1/json/<key>/…`).
    static func theSportsDBPath(_ path: String) -> String {
        var parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if let json = parts.firstIndex(of: "json"), json > 0, parts.indices.contains(json + 1), parts[json - 1] == "v1" {
            parts[json + 1] = "<key>"
        }
        return "/" + redacted(parts.joined(separator: "/"))
    }

    /// Drops anything that looks like a key or token (a long run of letters
    /// and digits); numbers and words stay.
    static func redacted(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).map { part -> String in
            let s = String(part)
            let looksSecret = s.count >= 20 && s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
                && s.contains(where: \.isNumber) && s.contains(where: \.isLetter)
            return looksSecret ? "<redacted>" : s
        }.joined(separator: "/")
    }
}

/// Watches Live TV's URLSessions and writes one entry per finished request.
final class LiveTVNetworkObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let api = LiveTVNetworkObserver(isImage: false)
    static let images = LiveTVNetworkObserver(isImage: true)

    private let isImage: Bool
    private let log: LiveTVNetworkLog

    init(isImage: Bool, log: LiveTVNetworkLog = .shared) {
        self.isImage = isImage
        self.log = log
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let url = task.originalRequest?.url else { return }
        let hosts = Set(LiveTVAccountStore.shared.accounts.compactMap { URL(string: $0.server)?.host?.lowercased() })
        let described = LiveTVNetworkLog.describe(url, providerHosts: hosts, isImage: isImage)
        let response = metrics.transactionMetrics.last { $0.response != nil }?.response as? HTTPURLResponse
        let context = LiveTVActivity.shared.snapshot()
        log.append(LiveTVNetworkEntry(
            date: Date(), service: described.service, endpoint: described.endpoint,
            status: response?.statusCode, bytes: task.countOfBytesReceived,
            ms: Int(metrics.taskInterval.duration * 1000),
            context: context.label, unattended: context.isUnattended
        ))
    }
}
#endif
