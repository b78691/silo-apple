#if os(tvOS)
import Foundation

/// An in-depth log of Live TV playback, for working out playback problems
/// with AetherEngine: every load and what it was asked for, each phase the
/// engine goes through, stalls, reconnects, format fallbacks, failures and
/// their diagnosis, what the stream turned out to be (codecs, resolution,
/// HDR, frame rate, audio), the TV's mode switches, a stats sample every
/// few seconds while playing, and the engine's own log lines while a Live
/// TV stream is open.
///
/// Kept on this Apple TV only, in Caches (never in a device backup), as
/// hourly files: a file whose hour ended more than 24 hours ago is deleted,
/// and the whole log never passes `maxTotalBytes`. Lines are capped in
/// length and in rate, and a line repeated back to back is written once
/// with a count, so a chatty engine can't fill it. Addresses, logins and
/// the provider's host never reach the file (`redact`).
///
/// Downloaded from Settings › Playback log › Send to iPhone, like the
/// network log.
final class LiveTVPlaybackLog: @unchecked Sendable {
    static let shared = LiveTVPlaybackLog()

    static let maxAge: TimeInterval = 86_400
    /// The whole log: about 24 hours of heavy engine output fits.
    static let maxTotalBytes = 8 * 1024 * 1024
    /// One hour's file; past it the rest of that hour is dropped (with a note).
    static let maxSegmentBytes = 2 * 1024 * 1024
    static let maxLineLength = 700
    /// Lines a second before the rest of that second is counted, not written.
    static let maxLinesPerSecond = 60

    private let queue = DispatchQueue(label: "org.silo.livetv.playbacklog", qos: .utility)
    private let directory: URL?
    private let clock: () -> Date

    // On `queue`.
    private var buffer = ""
    private var flushScheduled = false
    private var lastMessage: String?
    private var repeats = 0
    private var second: Int = 0
    private var linesThisSecond = 0
    private var droppedThisSecond = 0
    private var segmentFull: Set<String> = []
    private var lastPrune = Date.distantPast

    // Under `lock`: read from the engine's threads.
    private let lock = NSLock()
    private var captures = 0
    private var secrets: [String] = []
    private var secretsKey: String?

    private let timeFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    init(directory: URL? = LiveTVPlaybackLog.defaultDirectory(), clock: @escaping () -> Date = { Date() }) {
        self.directory = directory
        self.clock = clock
    }

    static func defaultDirectory() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LiveTV", isDirectory: true)
            .appendingPathComponent("PlaybackLog", isDirectory: true)
    }

    // MARK: Writing

    /// One event. `area`: player, preview, multiview, engine, display…
    func log(_ area: String, _ message: @autoclosure () -> String) {
        let date = clock()
        let text = redact(message())
        queue.async { self.write(area: area, text: text, date: date) }
    }

    /// A Live TV stream (player, preview tile, Multiview tile) opened or
    /// closed: AetherEngine's lines are kept while any is open
    /// (`LiveTVEngineLogTap`; the VOD player's are never Live TV's to keep).
    /// Also refreshes what `redact` hides (each account's login and host).
    func beginCapture(_ who: String) {
        refreshSecrets()
        lock.lock()
        captures += 1
        lock.unlock()
        LiveTVEngineLogTap.install()
        log("capture", "\(who) opened a stream")
    }

    /// What `redact` hides: each account's login, password and host. The
    /// Keychain is read again only when the accounts change (the preview
    /// tile begins a capture on every channel focus rests on).
    private func refreshSecrets() {
        let accounts = LiveTVAccountStore.shared.accounts
        let key = accounts.map { "\($0.id)|\($0.server)|\($0.username)" }.joined(separator: ",")
        lock.lock()
        let known = key == secretsKey
        lock.unlock()
        if known { return }
        var words: [String] = []
        var passwords: [String] = []
        for account in accounts {
            if let host = URL(string: account.server)?.host { words.append(host) }
            words.append(account.server)
            words.append(account.username)
            if let password = LiveTVAccountStore.shared.credentials(for: account)?.password {
                words.append(password)
                passwords.append(password)
            }
        }
        LiveTVEngineLogTap.registerSecrets(passwords)
        // Each also as it reads percent-encoded (inside another address).
        let trimmed = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let encoded = trimmed.compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }
        let cleaned = Set((trimmed + encoded).filter { $0.count >= 3 })
        lock.lock()
        // Longest first, so a server address goes before its host.
        secrets = cleaned.sorted { $0.count > $1.count }
        secretsKey = key
        lock.unlock()
    }

    func endCapture(_ who: String) {
        lock.lock()
        captures = max(captures - 1, 0)
        lock.unlock()
        log("capture", "\(who) closed its stream")
    }

    var isCapturing: Bool {
        lock.lock(); defer { lock.unlock() }
        return captures > 0
    }

    // MARK: Reading

    /// The log as text, oldest first, with what the Apple TV is.
    func exportText(now: Date = Date()) -> String {
        let body: String = queue.sync {
            flush()
            pruneFiles(now: now)
            return segmentFiles().compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined()
        }
        let cutoff = timeFormatter.string(from: now.addingTimeInterval(-Self.maxAge))
        // The oldest file can start up to an hour before the 24 hours.
        let lines = body.split(separator: "\n", omittingEmptySubsequences: true)
            .filter { $0.prefix(cutoff.count) >= Substring(cutoff) }
        return (header(now: now) + crashSection() + lines.map(String.init)).joined(separator: "\n") + "\n"
    }

    /// The crashes `LiveTVCrashRecorder` kept (Live TV's only), newest first, after the
    /// header. Indented, so no line starts with a digit: the log's own lines
    /// start with the year (the Playback log screen shows only those).
    private func crashSection() -> [String] {
        let reports = LiveTVCrashRecorder.reports()
        // After a relaunch no stream may have opened yet to set these.
        if !reports.isEmpty { refreshSecrets() }
        guard !reports.isEmpty else { return ["No crashes recorded in the last 7 days.", ""] }
        var lines = ["Crashes, newest first (\(reports.count)):"]
        for report in reports {
            // Redacted like every other line: an exception's reason or a
            // system message can hold a stream address with its login.
            lines += report.split(separator: "\n", omittingEmptySubsequences: false).map { "  " + redact(String($0)) }
        }
        return lines + [""]
    }

    /// Bytes on disk now (Settings shows it).
    func sizeOnDisk() -> Int {
        queue.sync {
            flush()
            return segmentFiles().reduce(0) { $0 + fileSize($1) }
        }
    }

    func clear() {
        queue.sync {
            buffer = ""
            lastMessage = nil
            repeats = 0
            segmentFull = []
            for file in segmentFiles() { try? FileManager.default.removeItem(at: file) }
        }
        // The app's own log (not a test's) clears the crash reports too.
        if directory == Self.defaultDirectory() { LiveTVCrashRecorder.clear() }
    }

    /// Deletes what's older than 24 hours (Live TV opening calls this, so
    /// old files go even when nothing new is written).
    func prune(now: Date = Date()) {
        queue.async { self.pruneFiles(now: now) }
    }

    // MARK: Redaction

    /// Every address becomes its kind ("<url live stream .ts>"), and each
    /// account's login, password and host is replaced, wherever it appears.
    func redact(_ text: String) -> String {
        var out = String(text.prefix(Self.maxLineLength * 2))
        lock.lock()
        let words = secrets
        lock.unlock()
        if out.contains("://") { out = Self.replaceURLs(out) }
        for word in words where out.contains(word) {
            out = out.replacingOccurrences(of: word, with: "<redacted>")
        }
        if out.count > Self.maxLineLength { out = String(out.prefix(Self.maxLineLength)) + "…" }
        return out.replacingOccurrences(of: "\n", with: " ⏎ ")
    }

    private static let urlPattern = try! NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.\-]*://[^\s"'<>\]\)]+"#)

    static func replaceURLs(_ text: String) -> String {
        let ns = text as NSString
        var out = ""
        var last = 0
        for match in urlPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            out += describe(URL(string: ns.substring(with: match.range)))
            last = match.range.location + match.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// What an address was, never the address. The engine's own server on
    /// this Apple TV (loopback) is kept as it is: its paths name segments and
    /// playlists, which is what a playback problem needs, and nothing private.
    static func describe(_ url: URL?) -> String {
        guard let url else { return "<url>" }
        if let host = url.host?.lowercased(), host == "127.0.0.1" || host == "localhost" || host == "::1" {
            // Without its query, which could carry the provider's address.
            return "loopback:\(url.port.map(String.init) ?? "")\(url.path)\(url.query == nil ? "" : "?…")"
        }
        let ext = url.pathExtension.isEmpty ? "" : " .\(url.pathExtension.lowercased())"
        let kind = LiveTVNetworkLog.providerEndpoint(url)
        if kind != "other" { return "<url \(kind)\(ext)>" }
        let scheme = url.scheme?.lowercased() ?? "url"
        return "<\(scheme)\(ext)>"
    }

    // MARK: On `queue`

    private func write(area: String, text: String, date: Date) {
        // The same line again: counted, written once when something else comes.
        let key = "\(area)|\(text)"
        if key == lastMessage {
            repeats += 1
            return
        }
        flushRepeats(date: date)
        lastMessage = key

        let thisSecond = Int(date.timeIntervalSince1970)
        if thisSecond != second {
            if droppedThisSecond > 0 {
                append("\(timeFormatter.string(from: date)) [log] \(droppedThisSecond) lines dropped (over \(Self.maxLinesPerSecond)/s)",
                       date: date)
            }
            second = thisSecond
            linesThisSecond = 0
            droppedThisSecond = 0
        }
        linesThisSecond += 1
        guard linesThisSecond <= Self.maxLinesPerSecond else {
            droppedThisSecond += 1
            return
        }
        append("\(timeFormatter.string(from: date)) [\(area)] \(text)", date: date)
    }

    private func flushRepeats(date: Date) {
        guard repeats > 0 else { return }
        append("\(timeFormatter.string(from: date)) [log] previous line repeated \(repeats) more times", date: date)
        repeats = 0
    }

    private func append(_ line: String, date: Date) {
        buffer += line + "\n"
        bufferHour = Self.hourKey(date)
        if buffer.utf8.count > 64 * 1024 { flush(); return }
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + 3) {
            self.flushScheduled = false
            self.flush()
        }
    }

    private var bufferHour = ""

    private func flush() {
        guard !buffer.isEmpty, let directory else { buffer = ""; return }
        let hour = bufferHour.isEmpty ? Self.hourKey(clock()) : bufferHour
        let file = directory.appendingPathComponent("playback-\(hour).log")
        let data = Data(buffer.utf8)
        buffer = ""
        if segmentFull.contains(hour) { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = fileSize(file)
        if size + data.count > Self.maxSegmentBytes {
            segmentFull.insert(hour)
            let note = "\(timeFormatter.string(from: clock())) [log] this hour's log is full; the rest of the hour isn't kept\n"
            appendData(Data(note.utf8), to: file)
            return
        }
        appendData(data, to: file)
        if Date().timeIntervalSince(lastPrune) > 600 { pruneFiles(now: clock()) }
    }

    private func appendData(_ data: Data, to file: URL) {
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Deletes files older than 24 hours, then the oldest until the log is
    /// under `maxTotalBytes`.
    private func pruneFiles(now: Date) {
        lastPrune = Date()
        let cutoffHour = Self.hourKey(now.addingTimeInterval(-Self.maxAge - 3600))
        var files = segmentFiles()
        for file in files where Self.hour(of: file) ?? "" <= cutoffHour {
            try? FileManager.default.removeItem(at: file)
        }
        files = segmentFiles()
        var total = files.reduce(0) { $0 + fileSize($1) }
        for file in files where total > Self.maxTotalBytes {
            total -= fileSize(file)
            try? FileManager.default.removeItem(at: file)
        }
        segmentFull = segmentFull.filter { $0 > cutoffHour }
    }

    /// Oldest first (the names sort by time).
    private func segmentFiles() -> [URL] {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        return files.filter { $0.lastPathComponent.hasPrefix("playback-") && $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func fileSize(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    /// `2026121421`: the UTC hour, so names sort by time.
    static func hourKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        return String(format: "%04d%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0)
    }

    static func hour(of file: URL) -> String? {
        let name = file.deletingPathExtension().lastPathComponent
        guard name.hasPrefix("playback-") else { return nil }
        return String(name.dropFirst("playback-".count))
    }

    // MARK: Header

    private func header(now: Date) -> [String] {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let s = IPTVSettings.shared
        return [
            "Silo Live TV playback log, exported \(timeFormatter.string(from: now))",
            "Live TV \(IPTVGuideView.liveTVVersion) · App \(version) (\(build)) · \(model) · \(ProcessInfo.processInfo.operatingSystemVersionString) · "
                + "\(ProcessInfo.processInfo.physicalMemory / 1_048_576) MB RAM · thermal \(ProcessInfo.processInfo.thermalState.rawValue)",
            "Settings: format=\(s.streamFormat.rawValue) buffer=\(s.bufferSize.rawValue) networkBuffer=\(s.networkBufferSeconds)s "
                + "dvr=\(s.dvrWindowSeconds)s frameRate=\(s.frameRateMatching.rawValue) deinterlace=\(s.deinterlacing.rawValue) "
                + "atmos=\(s.trueHDAtmos) autoReconnect=\(s.autoReconnect) autoBackup=\(s.autoBackup) preview=\(s.livePreview)",
            "Times are UTC. Addresses, logins and the provider's host are never written.",
            "",
        ]
    }
}
#endif
