#if os(tvOS)
import AetherEngine
import Foundation

/// Why a channel or a replay didn't play, in words a viewer can act on, and
/// whose side the problem is on: the provider's, the connection's, or the
/// app's. Shown on the player instead of a black screen.
struct LivePlaybackProblem: Equatable, Sendable {
    enum Side: String, Equatable, Sendable { case provider, network, app }

    enum Kind: Equatable, Sendable {
        case loginRejected, accountExpired, accountDisabled
        case connectionLimit(max: Int)
        /// 401 / 403 on the stream.
        case refused(status: Int)
        /// 404: the channel is off air, or the programme isn't archived.
        case notFound
        case rateLimited
        case providerError(status: Int)
        /// The provider answered with a page or a message, not video.
        case notVideo(message: String?)
        /// Connected, but no video arrived.
        case noData
        case unreachable
        case certificate
        /// Video arrived, but the player couldn't show it.
        case playerFailed(detail: String?)
        case noAccount
    }

    var kind: Kind
    var isCatchUp: Bool

    var side: Side {
        switch kind {
        case .unreachable: return .network
        case .playerFailed, .noAccount: return .app
        default: return .provider
        }
    }

    var sideLabel: String {
        switch side {
        case .provider: return LiveTVText.string("livetv.problem.sideProvider", "PROVIDER ISSUE")
        case .network: return LiveTVText.string("livetv.problem.sideNetwork", "CONNECTION ISSUE")
        case .app: return LiveTVText.string("livetv.problem.sideApp", "APP ISSUE")
        }
    }

    var title: String {
        switch kind {
        case .loginRejected:
            return LiveTVText.string("livetv.problem.login", "Your provider rejected your login")
        case .accountExpired:
            return LiveTVText.string("livetv.problem.expired", "Your provider account has expired")
        case .accountDisabled:
            return LiveTVText.string("livetv.problem.disabled", "Your provider has disabled this account")
        case .connectionLimit:
            return LiveTVText.string("livetv.problem.limit", "All of your provider's connections are in use")
        case .refused:
            return isCatchUp ? LiveTVText.string("livetv.problem.refusedReplay", "Your provider refused this replay")
                : LiveTVText.string("livetv.problem.refused", "Your provider refused this channel")
        case .notFound:
            return isCatchUp ? LiveTVText.string("livetv.problem.notArchived", "This programme isn't in your provider's archive")
                : LiveTVText.string("livetv.problem.offAir", "This channel is off air at your provider")
        case .rateLimited:
            return LiveTVText.string("livetv.problem.rateLimited", "Your provider is limiting connections right now")
        case .providerError:
            return LiveTVText.string("livetv.problem.serverError", "Your provider's server had a problem")
        case .notVideo:
            return LiveTVText.string("livetv.problem.notVideo", "Your provider sent a message instead of video")
        case .noData:
            return isCatchUp ? LiveTVText.string("livetv.problem.noDataReplay", "Your provider isn't sending this replay")
                : LiveTVText.string("livetv.problem.noData", "Your provider isn't sending any video")
        case .unreachable:
            return LiveTVText.string("livetv.problem.unreachable", "Can't reach your provider")
        case .certificate:
            return LiveTVText.string("livetv.problem.certificate", "Your provider's secure connection isn't trusted")
        case .playerFailed:
            return isCatchUp ? LiveTVText.string("livetv.problem.playerReplay", "Your provider is sending this replay, but Silo couldn't play it")
                : LiveTVText.string("livetv.problem.player", "Your provider is sending this channel, but Silo couldn't play it")
        case .noAccount:
            return LiveTVText.string("livetv.player.noAccount", "This channel's account is missing.")
        }
    }

    var detail: String {
        switch kind {
        case .loginRejected:
            return LiveTVText.string("livetv.problem.loginSub", "Check the username and password in Live TV Settings › Accounts, or ask your provider.")
        case .accountExpired:
            return LiveTVText.string("livetv.problem.expiredSub", "Renew it with your provider, then try again.")
        case .accountDisabled:
            return LiveTVText.string("livetv.problem.disabledSub", "Contact your provider to have it switched back on.")
        case .connectionLimit(let max):
            return LiveTVText.string("livetv.problem.limitSub", "Your plan allows \(max) stream(s) at once. Stop watching on another device, then try again.")
        case .refused(let status):
            return isCatchUp
                ? LiveTVText.string("livetv.problem.refusedReplaySub", "It answered \(status). Some providers don't offer catch-up on every channel, or only for part of the archive.")
                : LiveTVText.string("livetv.problem.refusedSub", "It answered \(status). This often means another device is still holding your connection, or the channel isn't in your package.")
        case .notFound:
            return isCatchUp
                ? LiveTVText.string("livetv.problem.notArchivedSub", "It has no recording of it (404). Archives can start late or skip programmes; try one that ended earlier, or watch live.")
                : LiveTVText.string("livetv.problem.offAirSub", "It says the stream doesn't exist right now (404). Try again later or pick another channel.")
        case .rateLimited:
            return LiveTVText.string("livetv.problem.rateLimitedSub", "Wait a minute, then try again.")
        case .providerError(let status):
            return LiveTVText.string("livetv.problem.serverErrorSub", "It answered with an error (\(status)). This is on the provider's side; try again in a few minutes.")
        case .notVideo(let message):
            if let message, !message.isEmpty {
                return LiveTVText.string("livetv.problem.notVideoQuote", "It said: “\(message)”")
            }
            return LiveTVText.string("livetv.problem.notVideoSub", "This usually means the channel or the replay isn't available to your account.")
        case .noData:
            return LiveTVText.string("livetv.problem.noDataSub", "The connection opened but no picture arrived. The channel may be down at the provider.")
        case .unreachable:
            return LiveTVText.string("livetv.problem.unreachableSub", "Check the Apple TV's internet connection. If other apps work, your provider's server may be down.")
        case .certificate:
            return LiveTVText.string("livetv.problem.certificateSub", "Its certificate was refused, so nothing was played. Ask your provider for an address that works.")
        case .playerFailed(let detail):
            let base = LiveTVText.string("livetv.problem.playerSub", "This looks like a problem in the app, not your provider.")
            return detail.map { "\(base) \($0)" } ?? base
        case .noAccount:
            return LiveTVText.string("livetv.problem.noAccountSub", "Add the account again in Live TV Settings › Accounts.")
        }
    }

    /// Trying the same thing again soon may work (not for a closed account).
    var isRetryable: Bool {
        switch kind {
        case .loginRejected, .accountExpired, .accountDisabled, .certificate, .noAccount: return false
        default: return true
        }
    }
}

/// Works out a `LivePlaybackProblem`: the account first (one `player_api`
/// request), then what the engine was told by the provider, then, only if
/// still unclear, a short look at the stream itself (its first few
/// kilobytes, read once the player has let go of the connection).
enum LivePlaybackDiagnosis {
    /// The account's state, from `player_api.php`.
    static func fromAccount(_ info: XtreamAccountInfo, now: Date = Date()) -> LivePlaybackProblem.Kind? {
        let status = info.userInfo.status?.lowercased() ?? "active"
        if info.userInfo.auth == 0 { return .loginRejected }
        if status.contains("expired") || (info.userInfo.expiresAt.map { $0 < now } ?? false) { return .accountExpired }
        if status != "active" { return .accountDisabled }
        if let active = info.userInfo.activeConnections, let max = info.userInfo.maxConnections, max > 0, active >= max {
            return .connectionLimit(max: max)
        }
        return nil
    }

    /// What the panel says when it refuses the login: "Expired", "Disabled",
    /// "Banned", or nothing (wrong username or password).
    static func accountKind(status: String?) -> LivePlaybackProblem.Kind {
        let s = status?.lowercased() ?? ""
        if s.isEmpty || s == "active" { return .loginRejected }
        if s.contains("expired") { return .accountExpired }
        return .accountDisabled
    }

    enum AccountOutcome: Equatable, Sendable {
        case fine
        case problem(LivePlaybackProblem.Kind)
        /// Every connection in use (may include the one just closed).
        case limit(max: Int)
        case unreachable
        /// No answer in time, or one that says nothing either way.
        case unknown
    }

    /// The account, as `player_api.php` reports it, within `timeout` (the
    /// client's own retries would otherwise hold the answer for minutes when
    /// the provider is down).
    static func checkAccount(_ client: XtreamClient, timeout: TimeInterval = 12) async -> AccountOutcome {
        await withTaskGroup(of: AccountOutcome.self) { group in
            group.addTask {
                do {
                    let info = try await client.accountInfo()
                    switch fromAccount(info) {
                    case .connectionLimit(let max)?: return .limit(max: max)
                    case let kind?: return .problem(kind)
                    case nil: return .fine
                    }
                } catch XtreamError.notAuthorized(let status) {
                    return .problem(accountKind(status: status))
                } catch XtreamError.transport {
                    return .unreachable
                } catch let error as URLError where error.code != .cancelled {
                    return .unreachable
                } catch {
                    return .unknown
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return .unknown
            }
            let first = await group.next() ?? .unknown
            group.cancelAll()
            return first
        }
    }

    static func probeIfNeeded(_ url: URL?, userAgent: String) async -> ProbeResult? {
        guard let url else { return nil }
        return await probe(url, userAgent: userAgent)
    }

    /// Puts the answers together: the account first (a closed account
    /// explains everything), then what the provider told the player, then
    /// what the stream itself sent. A full account explains a refusal only.
    static func verdict(account: AccountOutcome, engine: LivePlaybackProblem.Kind?, probe: ProbeResult?,
                        engineMessage: String?) -> LivePlaybackProblem.Kind {
        if case .problem(let kind) = account { return kind }
        func refusal(_ kind: LivePlaybackProblem.Kind) -> Bool {
            switch kind {
            case .refused, .rateLimited, .notVideo: return true
            default: return false
            }
        }
        let stream: LivePlaybackProblem.Kind
        if let engine {
            stream = engine
        } else if let probe {
            stream = fromProbe(probe, engineMessage: engineMessage)
        } else {
            stream = account == .unreachable ? .unreachable : .playerFailed(detail: engineMessage)
        }
        if case .limit(let max) = account, refusal(stream) { return .connectionLimit(max: max) }
        // The provider's API didn't answer and neither did the stream.
        if account == .unreachable, case .noData = stream { return .unreachable }
        return stream
    }

    /// What the provider told the engine, when it is a clear answer.
    static func fromEngine(_ info: PlaybackErrorInfo?) -> LivePlaybackProblem.Kind? {
        guard let info else { return nil }
        switch info.kind {
        case .sourceRateLimited: return .rateLimited
        case .sourceCertificateRejected: return .certificate
        case .liveSourceUnavailable: return .unreachable
        case .sourceRefused:
            return fromStatus(info.underlyingCode ?? 0)
        default: return nil
        }
    }

    static func fromStatus(_ status: Int) -> LivePlaybackProblem.Kind? {
        switch status {
        case 200..<300: return nil
        case 401, 403: return .refused(status: status)
        case 404, 410: return .notFound
        case 429, 509: return .rateLimited
        default: return .providerError(status: status)
        }
    }

    enum ProbeResult: Equatable, Sendable {
        case status(Int)
        case text(String)
        case video
        case empty
        case unreachable
        case certificate
    }

    static func fromProbe(_ result: ProbeResult, engineMessage: String?) -> LivePlaybackProblem.Kind {
        switch result {
        case .status(let status): return fromStatus(status) ?? .playerFailed(detail: engineMessage)
        case .text(let message): return .notVideo(message: message.isEmpty ? nil : message)
        case .empty: return .noData
        case .unreachable: return .unreachable
        case .certificate: return .certificate
        case .video: return .playerFailed(detail: engineMessage)
        }
    }

    /// Classifies the first bytes of a stream answer: MPEG-TS (sync byte
    /// 0x47), an HLS playlist, or text (a panel's error page or notice).
    static func classify(status: Int, body: Data) -> ProbeResult {
        if !(200..<300).contains(status) { return .status(status) }
        guard !body.isEmpty else { return .empty }
        if body.first == 0x47 { return .video }
        if let head = String(data: body.prefix(16), encoding: .utf8), head.hasPrefix("#EXTM3U") { return .video }
        // Binary that isn't text is taken as media in a format we don't sniff.
        guard let text = String(data: body.prefix(2048), encoding: .utf8) else { return .video }
        return .text(readable(text))
    }

    /// A panel's message, without markup, short enough to show.
    static func readable(_ text: String) -> String {
        var plain = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        plain = plain.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.count > 140 ? String(plain.prefix(140)) + "…" : plain
    }

    /// Reads the start of `url` (at most `limit` bytes, `timeout` seconds),
    /// through Live TV's one session, and says what came back.
    static func probe(_ url: URL, userAgent: String, limit: Int = 4096, timeout: TimeInterval = 10) async -> ProbeResult {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        let session = LiveTVURLSessionTransport.shared.session
        return await withTaskGroup(of: ProbeResult?.self) { group in
            group.addTask {
                let bytes: URLSession.AsyncBytes
                let status: Int
                do {
                    let (stream, response) = try await session.bytes(for: request)
                    bytes = stream
                    status = (response as? HTTPURLResponse)?.statusCode ?? 0
                } catch let error as URLError {
                    // No answer at all.
                    return error.code == .cancelled ? nil : (isCertificate(error) ? .certificate : .unreachable)
                } catch {
                    return .unreachable
                }
                // A live stream never ends by itself: close it as soon as
                // the start has been read, rather than trusting the bytes'
                // release to, so the probe never holds a provider connection.
                defer { bytes.task.cancel() }
                guard (200..<300).contains(status) else { return .status(status) }
                // It answered: whatever arrives (or doesn't) before a stall is the verdict.
                var body = Data()
                do {
                    for try await byte in bytes {
                        body.append(byte)
                        if body.count >= limit { break }
                    }
                } catch {}
                return classify(status: status, body: body)
            }
            group.addTask {
                // A safety net past the request's own timeout.
                try? await Task.sleep(nanoseconds: UInt64((timeout + 5) * 1_000_000_000))
                return .empty
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? .empty
        }
    }

    private static func isCertificate(_ error: URLError) -> Bool {
        switch error.code {
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }
}
#endif
