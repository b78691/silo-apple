#if os(tvOS)
import Foundation

enum XtreamError: Error, Equatable {
    /// The panel rejected the username or password, or the account is not
    /// active (`status` is what the panel said, e.g. "Expired").
    case notAuthorized(status: String?)
    case http(status: Int)
    case transport(code: Int)
    /// The response was not the JSON or XML we asked for (an HTML error page,
    /// a captive portal, a truncated body).
    case invalidResponse
    case cancelled
}

/// The result of asking for the XMLTV guide with a validator.
enum XMLTVDownload: Equatable {
    /// `304`: the cached guide is still current. Nothing was downloaded.
    case notModified
    /// The guide is in `file`, which the caller must delete.
    case downloaded(file: URL, etag: String?, lastModified: String?, bytes: Int64)
}

/// Talks to one Xtream account. Requests run one at a time (a per-account
/// serial queue), so a burst of triggers can never open parallel requests to
/// the same provider.
actor XtreamClient {
    let accountID: String
    private let credentials: XtreamCredentials
    private let transport: LiveTVTransport
    private let retry: LiveTVRetryPolicy
    private let log: LiveTVRequestLog
    private let userAgent: @Sendable () -> String
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let random: @Sendable () -> Double

    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(
        accountID: String,
        credentials: XtreamCredentials,
        transport: LiveTVTransport = LiveTVURLSessionTransport.shared,
        retry: LiveTVRetryPolicy = LiveTVRetryPolicy(),
        log: LiveTVRequestLog = .shared,
        userAgent: @escaping @Sendable () -> String = { LiveTVSettings.shared.userAgent },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
        },
        random: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.accountID = accountID
        self.credentials = credentials
        self.transport = transport
        self.retry = retry
        self.log = log
        self.userAgent = userAgent
        self.sleep = sleep
        self.random = random
    }

    // MARK: - API

    func accountInfo() async throws -> XtreamAccountInfo {
        let info: XtreamAccountInfo = try await decode(.accountInfo)
        guard info.isAuthenticated else { throw XtreamError.notAuthorized(status: info.userInfo.status) }
        return info
    }

    func liveCategories() async throws -> [XtreamCategory] {
        try await decodeArray(.liveCategories, objectMeansEmpty: true)
    }

    /// Every live channel in one request. An object here never means "no
    /// channels": overloaded or lapsing panels answer `{}` or
    /// `{"user_info":{"auth":0}}`, and taking that as an empty lineup would
    /// delete every channel.
    func liveStreams() async throws -> [XtreamLiveStream] {
        try await decodeArray(.liveStreams(categoryID: nil), objectMeansEmpty: false)
    }

    func shortEPG(streamID: Int) async throws -> XtreamShortEPG {
        try await decode(.shortEPG(streamID: streamID, limit: nil))
    }

    func simpleDataTable(streamID: Int) async throws -> XtreamShortEPG {
        try await decode(.simpleDataTable(streamID: streamID))
    }

    /// Downloads the XMLTV guide to a file, never into memory. Sends the
    /// previous validators so an unchanged guide costs a `304` and no body.
    /// `external`: a guide address the user set instead of the provider's
    /// (no credentials are added to it).
    /// `progress` hears bytes received and the size the server gave (if
    /// any) while the file comes in.
    func downloadXMLTV(etag: String?, lastModified: String?, from external: URL? = nil,
                       progress: (@Sendable (_ received: Int64, _ expected: Int64?) -> Void)? = nil) async throws -> XMLTVDownload {
        var request = external.map { makeRequest(url: $0) } ?? makeRequest(.xmltv)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        let (file, response) = try await perform(request, endpoint: .xmltv) { request in
            let downloaded: (URL, HTTPURLResponse)
            if let progress {
                downloaded = try await self.transport.download(for: request, progress: progress)
            } else {
                downloaded = try await self.transport.download(for: request)
            }
            let (file, response) = downloaded
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
                .int64Value ?? 0
            return ((file, response), size, response)
        }
        if response.statusCode == 304 {
            try? FileManager.default.removeItem(at: file)
            return .notModified
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
            .int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: file)
            throw XtreamError.invalidResponse
        }
        return .downloaded(
            file: file,
            etag: response.value(forHTTPHeaderField: "ETag"),
            lastModified: response.value(forHTTPHeaderField: "Last-Modified"),
            bytes: size
        )
    }

    /// The URL the player opens. No request is made here.
    nonisolated func streamURL(_ endpoint: XtreamEndpoint) -> URL {
        precondition(endpoint.isStream, "streamURL is for playback endpoints only")
        return endpoint.url(for: credentials)
    }

    // MARK: - Plumbing

    private func makeRequest(_ endpoint: XtreamEndpoint) -> URLRequest {
        makeRequest(url: endpoint.url(for: credentials))
    }

    private func makeRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(userAgent(), forHTTPHeaderField: "User-Agent")
        // URLSession decompresses gzip transparently; say so explicitly.
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("application/json, text/xml, */*", forHTTPHeaderField: "Accept")
        return request
    }

    private func decode<T: Decodable>(_ endpoint: XtreamEndpoint) async throws -> T {
        let data = try await fetch(endpoint)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw XtreamError.invalidResponse
        }
    }

    /// Arrays. With `objectMeansEmpty`, a misbehaving panel's `{}` or `null`
    /// counts as "nothing here"; without it, anything but an array is an
    /// invalid response.
    private func decodeArray<T: Decodable>(_ endpoint: XtreamEndpoint, objectMeansEmpty: Bool) async throws -> [T] {
        try Self.decodeArray(try await fetch(endpoint), objectMeansEmpty: objectMeansEmpty)
    }

    static func decodeArray<T: Decodable>(_ data: Data, objectMeansEmpty: Bool) throws -> [T] {
        if let array = try? JSONDecoder().decode([XtreamLossyElement<T>].self, from: data) {
            return array.compactMap(\.value)
        }
        let trimmed = String(decoding: data.prefix(16), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if objectMeansEmpty, trimmed.hasPrefix("{") || trimmed == "null" || trimmed.isEmpty { return [] }
        throw XtreamError.invalidResponse
    }

    private func fetch(_ endpoint: XtreamEndpoint) async throws -> Data {
        let request = makeRequest(endpoint)
        let (data, _) = try await perform(request, endpoint: endpoint) { request in
            let (data, response) = try await self.transport.data(for: request)
            return ((data, response), Int64(data.count), response)
        }
        return data
    }

    /// Runs one logical request with the retry policy, inside the account's
    /// serial queue, logging every attempt.
    private func perform<Value>(
        _ request: URLRequest,
        endpoint: XtreamEndpoint,
        attempt run: @escaping @Sendable (URLRequest) async throws -> ((Value, HTTPURLResponse), Int64, HTTPURLResponse)
    ) async throws -> (Value, HTTPURLResponse) {
        await acquire()
        defer { release() }

        var attempt = 0
        while true {
            if Task.isCancelled { throw XtreamError.cancelled }
            let started = Date()
            do {
                let (result, bytes, response) = try await run(request)
                let status = response.statusCode
                await record(endpoint, status: status, bytes: bytes, started: started, attempt: attempt)
                if (200...299).contains(status) || status == 304 {
                    return result
                }
                if status == 401 || status == 403 {
                    discard(result)
                    throw XtreamError.notAuthorized(status: nil)
                }
                guard retry.isRetryable(status: status),
                      let wait = retry.delay(
                        beforeRetry: attempt,
                        retryAfter: LiveTVRetryPolicy.retryAfter(response),
                        random: random()
                      )
                else {
                    discard(result)
                    throw XtreamError.http(status: status)
                }
                discard(result)
                try await sleep(wait)
            } catch let error as XtreamError {
                throw error
            } catch is CancellationError {
                throw XtreamError.cancelled
            } catch {
                if (error as? URLError)?.code == .cancelled { throw XtreamError.cancelled }
                await record(endpoint, status: nil, bytes: 0, started: started, attempt: attempt,
                             note: "error=\((error as? URLError)?.code.rawValue ?? -1)")
                guard retry.isRetryable(error: error),
                      let wait = retry.delay(beforeRetry: attempt, retryAfter: nil, random: random())
                else {
                    throw XtreamError.transport(code: (error as? URLError)?.code.rawValue ?? -1)
                }
                do { try await sleep(wait) } catch { throw XtreamError.cancelled }
            }
            attempt += 1
        }
    }

    private nonisolated func discard<Value>(_ value: Value) {
        if let (file, _) = value as? (URL, HTTPURLResponse), file.isFileURL {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func record(
        _ endpoint: XtreamEndpoint, status: Int?, bytes: Int64, started: Date, attempt: Int, note: String? = nil
    ) async {
        await log.append(LiveTVRequestRecord(
            date: started,
            accountID: accountID,
            endpoint: endpoint.logName,
            status: status,
            bytes: bytes,
            durationMs: Int(Date().timeIntervalSince(started) * 1000),
            attempt: attempt,
            note: note
        ))
    }

    private func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
#endif
