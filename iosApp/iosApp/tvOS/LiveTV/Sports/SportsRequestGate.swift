#if os(tvOS)
import Foundation
import os

enum SportsSourceError: Error, Equatable {
    /// The source pushed back recently (429, repeated failures) and is left
    /// alone until `SportsRequestGate.pausedUntil`.
    case paused
    case rateLimited
    case badStatus(Int)
}

/// Keeps one free sports API polite: at most `maxConcurrent` requests at
/// once and `perMinute` in any rolling minute, and a pause when it pushes
/// back. A 429 pauses at once (1, 2, 4, 8, then 10 minutes as they repeat,
/// or the server's Retry-After if longer); three failed requests in a row
/// (5xx, no connection) pause it for 10 minutes. Any success clears it.
///
/// While a source is paused its requests fail straight away with
/// `.paused`, so callers fall back to the cache or the other source
/// instead of retrying in a loop.
actor SportsRequestGate {
    /// ESPN's site API: unofficial, so kept well under what it allows. A
    /// cold start (nine days of twelve leagues) takes about two minutes;
    /// after that the cache keeps it to a handful a minute.
    static let espn = SportsRequestGate(name: "ESPN", maxConcurrent: 4, perMinute: 60)
    /// TheSportsDB's free key: documented as 30 a minute, but Cloudflare
    /// refuses bursts well before that.
    static let sportsDBFree = SportsRequestGate(name: "TheSportsDB", maxConcurrent: 1, perMinute: 8)
    /// TheSportsDB with the viewer's own (paid) key: 100 a minute allowed.
    static let sportsDBPremium = SportsRequestGate(name: "TheSportsDB+", maxConcurrent: 2, perMinute: 50)
    /// API-Sports with the viewer's own key (live match stats). Every plan
    /// counts requests per day; the free one also allows 10 a minute, so
    /// this stays under that whatever the plan.
    static let apiSports = SportsRequestGate(name: "API-Sports", maxConcurrent: 1, perMinute: 8)

    let name: String
    let maxConcurrent: Int
    let perMinute: Int
    private let clock: @Sendable () -> Date
    private var inFlight = 0
    private var started: [Date] = []
    private var consecutiveFailures = 0
    private(set) var pausedUntil: Date?
    private static let logger = Logger(subsystem: "org.siloserver.silo", category: "LiveTV.Sports")

    init(name: String, maxConcurrent: Int, perMinute: Int, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.name = name
        self.maxConcurrent = maxConcurrent
        self.perMinute = perMinute
        self.clock = clock
    }

    var isPaused: Bool {
        guard let pausedUntil else { return false }
        return clock() < pausedUntil
    }

    /// The viewer asked to try again: lift a pause.
    func resume() {
        pausedUntil = nil
        consecutiveFailures = 0
    }

    /// The body of a 2xx response; anything else throws.
    func data(for request: URLRequest, transport: LiveTVTransport) async throws -> Data {
        try await response(for: request, transport: transport).data
    }

    /// The body and headers of a 2xx response (API-Sports reports what is
    /// left of the day's requests in its headers); anything else throws.
    func response(for request: URLRequest, transport: LiveTVTransport) async throws -> (data: Data, response: HTTPURLResponse) {
        try await acquire()
        defer { release() }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch {
            if !Self.isCancellation(error) { recordFailure(rateLimited: false, retryAfter: nil) }
            throw error
        }
        switch response.statusCode {
        case 200..<300:
            recordSuccess()
            return (data, response)
        case 429:
            let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            recordFailure(rateLimited: true, retryAfter: retryAfter)
            throw SportsSourceError.rateLimited
        case 500...:
            recordFailure(rateLimited: false, retryAfter: nil)
            throw SportsSourceError.badStatus(response.statusCode)
        default:
            // A 404 for one game or team is not the source failing.
            throw SportsSourceError.badStatus(response.statusCode)
        }
    }

    // MARK: Budget

    private func acquire() async throws {
        while true {
            try Task.checkCancellation()
            let now = clock()
            if let pausedUntil, now < pausedUntil { throw SportsSourceError.paused }
            started.removeAll { now.timeIntervalSince($0) >= 60 || $0 > now }
            if inFlight < maxConcurrent, started.count < perMinute {
                inFlight += 1
                started.append(now)
                return
            }
            let wait: TimeInterval = started.count >= perMinute
                ? max(0.25, 60 - now.timeIntervalSince(started[0]))
                : 0.25
            try await Task.sleep(nanoseconds: UInt64(min(wait, 5) * 1_000_000_000))
        }
    }

    private func release() {
        inFlight = max(inFlight - 1, 0)
    }

    // MARK: Pausing

    func recordSuccess() {
        consecutiveFailures = 0
        pausedUntil = nil
    }

    func recordFailure(rateLimited: Bool, retryAfter: TimeInterval?) {
        consecutiveFailures += 1
        let pause: TimeInterval?
        if rateLimited {
            pause = max(retryAfter ?? 0, Self.backoff(afterFailures: consecutiveFailures))
        } else if consecutiveFailures >= 3 {
            pause = 10 * 60
        } else {
            pause = nil
        }
        if let pause {
            pausedUntil = clock().addingTimeInterval(pause)
            Self.logger.info("Sports: \(self.name, privacy: .public) paused for \(Int(pause))s")
        }
    }

    /// 1, 2, 4, 8, then 10 minutes.
    static func backoff(afterFailures count: Int) -> TimeInterval {
        min(60 * pow(2, Double(max(count, 1) - 1)), 10 * 60)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}

/// One GET through a gate, as Silo (nothing about the viewer is sent).
enum SportsHTTP {
    static func get(_ url: URL, gate: SportsRequestGate, transport: LiveTVTransport,
                    headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Silo", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return try await gate.data(for: request, transport: transport)
    }
}
#endif
