#if os(tvOS)
import Compression
import Foundation
import XCTest
@testable import Silo

/// A scripted Xtream provider. Every request the app makes lands here and is
/// counted; nothing reaches the network.
final class MockXtreamServer: LiveTVTransport, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
        /// Served by copying this file (large guides), instead of `body`.
        var file: URL?
        /// Seconds before `data(for:)` answers; cancellation ends the wait.
        var delay: TimeInterval = 0
    }

    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    /// Replies keyed by route ("player_api", an action name, or "xmltv.php").
    /// A list is consumed one reply per request; the last reply repeats.
    private var routes: [String: [Reply]] = [:]

    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    var routesHit: [String] { requests.map(Self.route) }

    func reset() {
        lock.lock(); _requests.removeAll(); lock.unlock()
    }

    func set(_ route: String, _ replies: Reply...) {
        lock.lock(); routes[route] = replies; lock.unlock()
    }

    static func route(_ request: URLRequest) -> String {
        guard let url = request.url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "?" }
        if c.path == "/xmltv.php" { return "xmltv.php" }
        if c.path == "/player_api.php" {
            return c.queryItems?.first(where: { $0.name == "action" })?.value ?? "player_api"
        }
        return c.path
    }

    private func rawReply(for request: URLRequest) -> (Reply, HTTPURLResponse) {
        lock.lock()
        _requests.append(request)
        let key = Self.route(request)
        var list = routes[key] ?? [Reply(status: 404)]
        let reply = list.count > 1 ? list.removeFirst() : list[0]
        routes[key] = list
        lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: reply.headers)!
        return (reply, response)
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (reply, response) = rawReply(for: request)
        if reply.delay > 0 { try await Task.sleep(nanoseconds: UInt64(reply.delay * 1_000_000_000)) }
        return (reply.body, response)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        let (reply, response) = rawReply(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mock-\(UUID().uuidString).xml")
        if let source = reply.file {
            try FileManager.default.copyItem(at: source, to: file)
        } else {
            try reply.body.write(to: file)
        }
        return (file, response)
    }
}

/// An isolated Live TV world for one test: its own defaults suite, Keychain
/// service, cache file, request log and mock provider.
final class LiveTVTestWorld {
    let suite = "livetv.tests.\(UUID().uuidString)"
    let settings: LiveTVSettings
    let keychain: LiveTVKeychain
    let accounts: LiveTVAccountStore
    let storePath: String
    let store: LiveTVStore
    let server = MockXtreamServer()
    let log = LiveTVRequestLog()
    let clients: LiveTVClientRegistry
    var sleeps: [TimeInterval] { sleepRecorder.values }
    private let sleepRecorder = SleepRecorder()
    var clock: Date
    let sync: LiveTVSyncService

    final class SleepRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _values: [TimeInterval] = []
        var values: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return _values }
        func append(_ v: TimeInterval) { lock.lock(); _values.append(v); lock.unlock() }
    }

    final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }
    let clockBox: Clock

    init(now: Date = Date(timeIntervalSince1970: 1_796_716_800)) { // 2026-12-08 08:00 UTC
        clock = now
        clockBox = Clock(now)
        settings = LiveTVSettings(defaults: UserDefaults(suiteName: suite)!)
        keychain = LiveTVKeychain(service: "org.silo.livetv.tests.\(UUID().uuidString)")
        accounts = LiveTVAccountStore(settings: settings, keychain: keychain)
        storePath = FileManager.default.temporaryDirectory
            .appendingPathComponent("livetv-\(UUID().uuidString).sqlite").path
        store = LiveTVStore(path: storePath)
        let recorder = sleepRecorder
        clients = LiveTVClientRegistry(
            transport: server, retry: LiveTVRetryPolicy(), log: log,
            sleep: { recorder.append($0) }
        )
        let box = clockBox
        sync = LiveTVSyncService(store: store, accounts: accounts, settings: settings, clients: clients,
                                 now: { box.now })
    }

    func advance(hours: Double) { clockBox.now = clockBox.now.addingTimeInterval(hours * 3600) }
    var now: Date { clockBox.now }

    func tearDown() async {
        UserDefaults().removePersistentDomain(forName: suite)
        keychain.removeAll()
        await store.close()
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: storePath + suffix) }
    }

    @discardableResult
    func addAccount(username: String = "silo_user", name: String = "Home Provider") throws -> LiveTVAccount {
        let credentials = XtreamCredentials(server: "http://line.provider.tv:8080", username: username,
                                            password: "p@ss+word")!
        return try accounts.add(name: name, credentials: credentials, now: now)
    }

    /// A healthy provider with `channels` channels across `categories` groups
    /// and a guide covering three days for every channel.
    func serveProvider(channels: Int = 6, categories: Int = 2, guideHours: Int = 72) {
        server.set("player_api", .init(body: LiveTVFixtures.accountInfo(now: now)))
        server.set("get_live_categories", .init(body: LiveTVFixtures.categories(categories)))
        server.set("get_live_streams", .init(body: LiveTVFixtures.streams(channels, categories: categories)))
        server.set("xmltv.php", .init(body: Data(LiveTVFixtures.xmltv(channels: channels, from: now.addingTimeInterval(-3600),
                                                                    hours: guideHours).utf8),
                                      headers: ["ETag": "\"guide-1\""]))
    }
}

enum LiveTVFixtures {
    static func accountInfo(now: Date, maxConnections: Int = 2) -> Data {
        Data("""
        {"user_info":{"username":"silo_user","password":"x","auth":1,"status":"Active","exp_date":"1804982400",
         "is_trial":"0","active_cons":"1","created_at":"1700000000","max_connections":"\(maxConnections)",
         "allowed_output_formats":["m3u8","ts"]},
         "server_info":{"url":"line.provider.tv","port":"8080","https_port":"8443","server_protocol":"http",
         "timezone":"Europe/London","timestamp_now":\(Int(now.timeIntervalSince1970)),"time_now":"2026-12-08 08:00:00"}}
        """.utf8)
    }

    static func categories(_ count: Int) -> Data {
        let items = (0..<count).map { #"{"category_id":"\#($0 + 1)","category_name":"UK | Group \#($0 + 1)","parent_id":0}"# }
        return Data("[\(items.joined(separator: ","))]".utf8)
    }

    static func streams(_ count: Int, categories: Int) -> Data {
        var out = "["
        out.reserveCapacity(count * 260)
        for i in 0..<count {
            if i > 0 { out += "," }
            let category = i % max(categories, 1) + 1
            // Alternate number/string types the way real panels do.
            let id = i % 2 == 0 ? "\(10_000 + i)" : "\"\(10_000 + i)\""
            out += #"{"num":\#(i + 101),"name":"Channel \#(i + 1) HD","stream_type":"live","stream_id":\#(id),"#
            out += #""stream_icon":"http://logos.example/\#(i).png","epg_channel_id":"ch\#(i).uk","added":"1700000000","#
            out += #""category_id":"\#(category)","custom_sid":"","tv_archive":\#(i % 3 == 0 ? 1 : 0),"#
            out += #""direct_source":"","tv_archive_duration":"\#(i % 3 == 0 ? 7 : 0)"}"#
        }
        out += "]"
        return Data(out.utf8)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    static func xmltvStamp(_ date: Date) -> String {
        stampFormatter.string(from: date) + " +0000"
    }

    static func xmltv(channels: Int, from: Date, hours: Int, slotMinutes: Int = 30) -> String {
        var out = #"<?xml version="1.0" encoding="UTF-8"?>"# + "\n<tv generator-info-name=\"mock\">\n"
        for i in 0..<channels {
            out += #"<channel id="ch\#(i).uk"><display-name>Channel \#(i + 1)</display-name></channel>"# + "\n"
        }
        let slots = hours * 60 / slotMinutes
        for i in 0..<channels {
            for s in 0..<slots {
                let start = from.addingTimeInterval(TimeInterval(s * slotMinutes * 60))
                let stop = start.addingTimeInterval(TimeInterval(slotMinutes * 60))
                out += #"<programme start="\#(xmltvStamp(start))" stop="\#(xmltvStamp(stop))" channel="ch\#(i).uk">"#
                out += "<title lang=\"en\">Show \(s) &amp; Co</title><desc>Episode \(s).</desc></programme>\n"
            }
        }
        out += "</tv>\n"
        return out
    }

    /// Wraps `data` as a gzip file (header + raw DEFLATE + zero trailer; the
    /// decoder ignores the trailer).
    static func gzip(_ data: Data) -> Data {
        let capacity = data.count + 1024
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { dst.deallocate() }
        let written = data.withUnsafeBytes { src in
            compression_encode_buffer(dst, capacity, src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil,
                                      COMPRESSION_ZLIB)
        }
        var out = Data([0x1F, 0x8B, 8, 0x08, 0, 0, 0, 0, 0, 3])
        out.append(contentsOf: Array("guide.xml".utf8) + [0])
        out.append(dst, count: written)
        out.append(contentsOf: [UInt8](repeating: 0, count: 8))
        return out
    }
}

/// Samples the process's physical footprint (what jetsam counts).
final class MemorySampler: @unchecked Sendable {
    private let lock = NSLock()
    private var peak: UInt64 = 0
    private var timer: DispatchSourceTimer?

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }

    func start() {
        peak = Self.footprint()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = Self.footprint()
            self.lock.lock()
            if now > self.peak { self.peak = now }
            self.lock.unlock()
        }
        timer.resume()
        self.timer = timer
    }

    func stop() -> UInt64 {
        timer?.cancel()
        timer = nil
        lock.lock(); defer { lock.unlock() }
        return max(peak, Self.footprint())
    }
}
#endif
