#if os(tvOS)
import Foundation
import Network

/// A tiny web server for the phone backup: open only while the Back up or
/// Restore screen is on, only to devices on the local network, and only at
/// one random address shown in the QR code (`http://<this TV>:<port>/<token>`).
/// Anything else gets 404.
///
/// - `.send`: the address downloads the (already encrypted) backup file.
/// - `.receive`: the address is an upload page; the first backup file
///   uploaded is handed to the screen, which asks for its password.
///
/// Only encrypted backups cross the network; passwords are typed on the TV.
final class LiveTVPhoneLink: @unchecked Sendable {
    enum Mode {
        case send(Data, fileName: String)
        case receive
    }

    enum Event: Sendable {
        /// Listening at this address.
        case ready(URL)
        /// No local network address (not connected).
        case noNetwork
        /// A phone downloaded the backup.
        case sent
        /// A phone uploaded this file (starts like a backup; not yet opened).
        case received(Data)
        case failed
    }

    static let maxUpload = 32 << 20
    private static let maxHeader = 16 << 10
    private static let connectionTimeout: TimeInterval = 120

    let token: String
    private let mode: Mode
    private let onEvent: @MainActor (Event) -> Void
    private let queue = DispatchQueue(label: "org.silo.livetv.phonelink", qos: .userInitiated)
    /// On `queue`.
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var receivedUpload = false

    init?(mode: Mode, onEvent: @escaping @MainActor (Event) -> Void) {
        guard let random = LiveTVBackupFile.randomBytes(16) else { return nil }
        token = random.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        self.mode = mode
        self.onEvent = onEvent
    }

    deinit { listener?.cancel() }

    func start() {
        queue.async { self.startListener() }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.connections.values.forEach { $0.cancel() }
            self.connections = [:]
        }
    }

    private func emit(_ event: Event) {
        let onEvent = onEvent
        Task { @MainActor in onEvent(event) }
    }

    // MARK: Listener

    private func startListener() {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        guard let listener = try? NWListener(using: parameters) else {
            emit(.failed)
            return
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard let port = listener?.port?.rawValue, let host = Self.localIPv4(),
                      let url = URL(string: "http://\(host):\(port)/\(self.token)")
                else { self.emit(.noNetwork); return }
                self.emit(.ready(url))
            case .failed:
                self.emit(.failed)
            default:
                break
            }
        }
        listener.start(queue: queue)
    }

    /// The TV's IPv4 address on the local network (Ethernet or Wi-Fi).
    static func localIPv4() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var best: (rank: Int, address: String)?
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & (IFF_UP | IFF_RUNNING) == (IFF_UP | IFF_RUNNING), flags & IFF_LOOPBACK == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0
            else { continue }
            let text = String(cString: host)
            guard !text.hasPrefix("169.254.") else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            let rank = name == "en0" ? 0 : (name.hasPrefix("en") ? 1 : 2)
            if best.map({ rank < $0.rank }) ?? true { best = (rank, text) }
        }
        return best?.address
    }

    // MARK: Connections

    private final class Pending {
        var data = Data()
        var head: LiveTVHTTPHead?
        var bodyStart = 0
    }

    /// On `queue`.
    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.connections[id] = nil
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectionTimeout) { [weak connection] in connection?.cancel() }
        read(connection, Pending())
    }

    private func read(_ connection: NWConnection, _ pending: Pending) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 << 10) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            if let data { pending.data.append(data) }
            if pending.head == nil {
                if let end = pending.data.range(of: Data("\r\n\r\n".utf8)) {
                    guard let head = LiveTVHTTPHead(pending.data[pending.data.startIndex..<end.lowerBound]) else {
                        return self.respond(connection, status: "400 Bad Request", text: "Bad request")
                    }
                    pending.head = head
                    pending.bodyStart = end.upperBound - pending.data.startIndex
                } else if pending.data.count > Self.maxHeader {
                    return self.respond(connection, status: "400 Bad Request", text: "Bad request")
                }
            }
            if let head = pending.head {
                guard head.contentLength <= Self.maxUpload else {
                    return self.respond(connection, status: "413 Payload Too Large", text: "That file is too big to be a backup.")
                }
                if pending.data.count - pending.bodyStart >= head.contentLength {
                    let start = pending.data.startIndex + pending.bodyStart
                    let body = pending.data[start..<(start + head.contentLength)]
                    return self.handle(head, body: Data(body), on: connection)
                }
            }
            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, pending)
            }
        }
    }

    private func handle(_ head: LiveTVHTTPHead, body: Data, on connection: NWConnection) {
        guard Self.sameToken(head.path, "/" + token) else {
            return respond(connection, status: "404 Not Found", text: "Not found")
        }
        switch (mode, head.method) {
        case (.send(let file, let fileName), "GET"):
            respond(connection, status: "200 OK", contentType: "application/octet-stream", body: file,
                    extra: ["Content-Disposition": "attachment; filename=\"\(fileName)\""]) { [weak self] in
                self?.emit(.sent)
            }
        case (.receive, "GET"):
            respond(connection, status: "200 OK", contentType: "text/html; charset=utf-8",
                    body: Data(LiveTVPhoneLinkPage.html.utf8))
        case (.receive, "POST"):
            guard !receivedUpload else {
                return respond(connection, status: "409 Conflict",
                               text: "Your Apple TV already has a backup. Finish there, or open Restore again.")
            }
            guard LiveTVBackupFile.looksLikeBackup(body) else {
                return respond(connection, status: "400 Bad Request", text: "That isn't a Silo Live TV backup file.")
            }
            receivedUpload = true
            respond(connection, status: "200 OK", text: "Sent. Enter the backup's password on your Apple TV to finish.")
            emit(.received(body))
        default:
            respond(connection, status: "405 Method Not Allowed", text: "Not allowed")
        }
    }

    private func respond(_ connection: NWConnection, status: String, text: String) {
        respond(connection, status: status, contentType: "text/plain; charset=utf-8", body: Data(text.utf8))
    }

    private func respond(_ connection: NWConnection, status: String, contentType: String, body: Data,
                         extra: [String: String] = [:], sent: (() -> Void)? = nil) {
        var lines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "Referrer-Policy: no-referrer",
            "Connection: close",
        ]
        lines += extra.map { "\($0.key): \($0.value)" }
        var response = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        response.append(body)
        // The final message: the TCP close follows the response's last byte,
        // so the phone reads all of it. Cancelling after a plain send could
        // tear the connection down first ("network connection was lost").
        connection.send(content: response, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { error in
            if error == nil { sent?() }
            connection.cancel()
        })
    }

    /// Compares the whole path, without stopping at the first difference.
    static func sameToken(_ path: String, _ expected: String) -> Bool {
        let path = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let a = Array(path.utf8), b = Array(expected.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// The request line and the one header the link needs.
struct LiveTVHTTPHead: Equatable {
    var method: String
    var path: String
    var contentLength: Int

    init?(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let request = lines.first?.split(separator: " ") ?? []
        guard request.count == 3, request[2].hasPrefix("HTTP/1.") else { return nil }
        method = String(request[0])
        path = String(request[1])
        contentLength = 0
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length"
            else { continue }
            guard let length = Int(parts[1].trimmingCharacters(in: .whitespaces)), length >= 0 else { return nil }
            contentLength = length
        }
    }
}

/// The upload page the Restore QR code opens on the phone.
enum LiveTVPhoneLinkPage {
    static let html = """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="referrer" content="no-referrer">
    <title>Restore Live TV</title>
    <style>
    :root { color-scheme: light dark; --bg: #f2f2f7; --card: #fff; --text: #111; --muted: #6b6b70; --accent: #0a84ff; }
    @media (prefers-color-scheme: dark) { :root { --bg: #000; --card: #1c1c1e; --text: #f5f5f7; --muted: #98989f; } }
    body { margin: 0; background: var(--bg); color: var(--text); font: 17px/1.45 -apple-system, system-ui, sans-serif; }
    main { max-width: 480px; margin: 0 auto; padding: 32px 16px; }
    h1 { font-size: 28px; margin: 0 0 8px; }
    p { color: var(--muted); margin: 0 0 24px; }
    .card { background: var(--card); border-radius: 16px; padding: 20px; }
    label { display: block; text-align: center; background: var(--accent); color: #fff; font-weight: 600;
            border-radius: 12px; padding: 16px; cursor: pointer; }
    input { display: none; }
    #status { margin: 16px 0 0; color: var(--text); min-height: 1.5em; text-align: center; }
    </style></head>
    <body><main>
    <h1>Restore Live TV</h1>
    <p>Choose the Silo Live TV backup file (.silotvbackup) you saved. It stays encrypted on the way;
    you'll enter its password on your Apple TV.</p>
    <div class="card">
    <label for="file">Choose backup file</label>
    <input id="file" type="file">
    <div id="status" role="status"></div>
    </div>
    </main>
    <script>
    const input = document.getElementById('file'), status = document.getElementById('status');
    input.addEventListener('change', async () => {
      const file = input.files[0];
      if (!file) return;
      status.textContent = 'Sending…';
      try {
        const response = await fetch(location.pathname, { method: 'POST', body: file,
          headers: { 'Content-Type': 'application/octet-stream' } });
        status.textContent = await response.text();
      } catch (e) {
        status.textContent = "Couldn't reach your Apple TV. Check you're on the same network and the Restore screen is still open.";
      }
      input.value = '';
    });
    </script>
    </body></html>
    """
}
#endif
