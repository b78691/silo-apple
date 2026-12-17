#if os(tvOS)
import Foundation

/// What every Xtream request goes through. Production uses
/// `LiveTVURLSessionTransport`; tests substitute a mock server.
protocol LiveTVTransport: Sendable {
    /// A small JSON response held in memory.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// A large response streamed to a file the caller owns afterwards.
    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse)
    /// The same, reporting bytes received so far and the size the server
    /// gave (nil when it gave none) every half second or so.
    func download(for request: URLRequest,
                  progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void) async throws -> (URL, HTTPURLResponse)
}

extension LiveTVTransport {
    /// Transports that can't tell (test doubles) just download.
    func download(for request: URLRequest,
                  progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void) async throws -> (URL, HTTPURLResponse) {
        try await download(for: request)
    }
}

enum LiveTVNetworkError: Error, Equatable {
    case notHTTP
}

/// The one URLSession Live TV uses. At most two connections per provider
/// host; no cookies or URL cache (Live TV keeps its own store).
final class LiveTVURLSessionTransport: LiveTVTransport, @unchecked Sendable {
    static let shared = LiveTVURLSessionTransport()

    let session: URLSession

    init(configuration: URLSessionConfiguration = LiveTVURLSessionTransport.defaultConfiguration()) {
        // Every request is written to the on-device network log.
        session = URLSession(configuration: configuration, delegate: LiveTVNetworkObserver.api, delegateQueue: nil)
    }

    static func defaultConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 30
        // The XMLTV download may legitimately take minutes on a slow line.
        config.timeoutIntervalForResource = 15 * 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        return config
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LiveTVNetworkError.notHTTP }
        return (data, http)
    }

    func download(for request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try await download(for: request, delegate: nil)
    }

    func download(for request: URLRequest,
                  progress: @escaping @Sendable (_ received: Int64, _ expected: Int64?) -> Void) async throws -> (URL, HTTPURLResponse) {
        let watcher = LiveTVDownloadWatcher(report: progress)
        defer { watcher.stop() }
        return try await download(for: request, delegate: watcher)
    }

    private func download(for request: URLRequest, delegate: (any URLSessionTaskDelegate)?) async throws -> (URL, HTTPURLResponse) {
        let (temp, response) = try await session.download(for: request, delegate: delegate)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: temp)
            throw LiveTVNetworkError.notHTTP
        }
        // The system deletes `temp` when this call returns; move it first.
        let owned = FileManager.default.temporaryDirectory
            .appendingPathComponent("livetv-\(UUID().uuidString).download")
        try FileManager.default.moveItem(at: temp, to: owned)
        return (owned, http)
    }
}

/// Watches one download's byte counts, twice a second, for a progress
/// figure. The task's own counters, read from the task this delegate is
/// handed as it is created: the session's delegate (the network log) still
/// gets every other callback.
private final class LiveTVDownloadWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Int64, Int64?) -> Void
    private let lock = NSLock()
    private var poll: Task<Void, Never>?
    private var stopped = false

    init(report: @escaping @Sendable (Int64, Int64?) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let report = self.report
        nonisolated(unsafe) let task = task
        let poll = Task.detached(priority: .utility) {
            while !Task.isCancelled, task.state == .running || task.state == .suspended {
                let expected = task.countOfBytesExpectedToReceive
                report(task.countOfBytesReceived, expected > 0 ? expected : nil)
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        lock.lock()
        if stopped { poll.cancel() } else { self.poll = poll }
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopped = true
        poll?.cancel()
        poll = nil
        lock.unlock()
    }
}

/// Retries for transient provider failures only: timeouts, 5xx and 429.
/// Three retries at roughly 2 s, 8 s and 30 s with jitter, honouring
/// `Retry-After`, then the request fails and the account backs off for the
/// rest of its refresh interval (`LiveTVSyncService`).
struct LiveTVRetryPolicy: Sendable {
    var delays: [TimeInterval] = [2, 8, 30]
    /// ± fraction applied to each delay.
    var jitter: Double = 0.2
    /// A `Retry-After` longer than this gives up instead of waiting.
    var maxRetryAfter: TimeInterval = 120

    static let none = LiveTVRetryPolicy(delays: [])

    func isRetryable(status: Int) -> Bool {
        status == 429 || (500...599).contains(status)
    }

    func isRetryable(error: Error) -> Bool {
        guard let url = error as? URLError else { return false }
        switch url.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet:
            return true
        default:
            return false
        }
    }

    /// The wait before retry number `attempt` (0-based), or nil to stop.
    func delay(beforeRetry attempt: Int, retryAfter: TimeInterval?, random: Double) -> TimeInterval? {
        guard attempt < delays.count else { return nil }
        if let retryAfter {
            return retryAfter <= maxRetryAfter ? max(retryAfter, 0) : nil
        }
        let base = delays[attempt]
        return base * (1 + jitter * (random * 2 - 1))
    }

    /// `Retry-After` as seconds or an HTTP date.
    static func retryAfter(_ response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces)
        else { return nil }
        if let seconds = TimeInterval(value) { return seconds }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max($0.timeIntervalSince(now), 0) }
    }
}

/// One provider request, as logged. Never holds credentials or full URLs.
struct LiveTVRequestRecord: Sendable, Equatable, Codable {
    var date: Date
    var accountID: String
    var endpoint: String
    var status: Int?
    var bytes: Int64
    var durationMs: Int
    var attempt: Int
    var note: String?

    var line: String {
        let statusText = status.map(String.init) ?? "-"
        let noteText = note.map { " \($0)" } ?? ""
        return "[LiveTV] request account=\(accountID) endpoint=\(endpoint) status=\(statusText) "
            + "bytes=\(bytes) ms=\(durationMs) attempt=\(attempt)\(noteText)"
    }
}

/// Counts and remembers provider requests. Settings › Accounts shows the
/// count for the last 24 hours; debug builds also print each one.
actor LiveTVRequestLog {
    static let shared = LiveTVRequestLog()

    private var records: [LiveTVRequestRecord] = []
    private let capacity = 500

    func append(_ record: LiveTVRequestRecord) {
        records.append(record)
        if records.count > capacity { records.removeFirst(records.count - capacity) }
        #if DEBUG
        print(record.line)
        #endif
    }

    func all() -> [LiveTVRequestRecord] { records }

    func count(since date: Date, accountID: String? = nil) -> Int {
        records.filter { $0.date >= date && (accountID == nil || $0.accountID == accountID) }.count
    }

    func removeAll() { records.removeAll() }
}
#endif
