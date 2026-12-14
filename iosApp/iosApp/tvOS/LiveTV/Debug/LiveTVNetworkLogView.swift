#if os(tvOS)
import SwiftUI

/// Settings › Network activity: every request Live TV made, newest first,
/// with the ones made while nothing of Live TV was on screen flagged. The
/// log stays on this Apple TV; Send to iPhone hands a text copy to a phone
/// on the same network (it holds no logins, keys, provider addresses or
/// full URLs).
struct LiveTVNetworkLogView: View {
    var onClose: () -> Void

    private enum Field: Hashable { case send, clear, done, entry(Int) }

    @State private var entries: [LiveTVNetworkEntry] = []
    @State private var summary: [LiveTVNetworkLog.ServiceSummary] = []
    @State private var loaded = false
    @State private var sharing = false
    @State private var confirmClear = false
    @FocusState private var focus: Field?

    private static let shown = 300

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                header
                verdict
                services
                buttons
                list
            }
            .padding(.horizontal, 88)
            .padding(.top, 70)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand { onClose() }
        .task { await reload(); focus = .done }
        .fullScreenCover(isPresented: $sharing) {
            LiveTVLogShareView { sharing = false }
        }
        .confirmationDialog(t("livetv.netlog.clearTitle", "Clear the network log?"), isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button(t("livetv.netlog.clear", "Clear"), role: .destructive) {
                LiveTVNetworkLog.shared.clear()
                Task { await reload() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("livetv.netlog.title", "Network activity")).font(.liveTV(46, .bold)).tracking(-1)
            Text(t("livetv.netlog.explain",
                   "Every request Live TV makes: your provider, ESPN, TheSportsDB, API-Sports and logos. Kept on this Apple TV for 24 hours, without logins, keys or addresses. Video streams aren't listed."))
                .font(.liveTV(20)).foregroundStyle(LiveTVTokens.Color.white(0.62))
                .frame(maxWidth: 1400, alignment: .leading)
        }
    }

    @ViewBuilder
    private var verdict: some View {
        if loaded {
            let unattended = summary.reduce(0) { $0 + $1.unattended }
            Label(unattended == 0
                  ? t("livetv.netlog.clean", "Last 24 hours: no requests while Live TV wasn't in use")
                  : t("livetv.netlog.flagged", "Last 24 hours: \(unattended) requests while Live TV wasn't in use (marked ⚠️)"),
                  systemImage: unattended == 0 ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                .font(.liveTV(24, .semibold))
                .foregroundStyle(unattended == 0 ? Color.green : LiveTVTokens.Color.destructiveText)
        }
    }

    private var services: some View {
        HStack(spacing: 14) {
            if loaded && summary.isEmpty {
                Text(t("livetv.netlog.none", "No requests in the last 24 hours."))
                    .font(.liveTV(20)).foregroundStyle(LiveTVTokens.Color.white(0.6))
            }
            ForEach(summary, id: \.service) { s in
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.service).font(.liveTV(18, .semibold)).foregroundStyle(LiveTVTokens.Color.white(0.7))
                    Text(verbatim: "\(s.total)").font(.liveTV(30, .bold).monospacedDigit())
                    if s.unattended > 0 {
                        Text(verbatim: "⚠️ \(s.unattended)").font(.liveTV(16, .semibold))
                            .foregroundStyle(LiveTVTokens.Color.destructiveText)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LiveTVTokens.Color.white(0.06)))
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 16) {
            button(t("livetv.netlog.send", "Send to iPhone"), "iphone.and.arrow.forward", .send) { sharing = true }
            button(t("livetv.netlog.clear", "Clear"), "trash", .clear) { confirmClear = true }
            button(t("livetv.phone.done", "Done"), "checkmark", .done) { onClose() }
        }
        .focusSection()
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(entries.prefix(Self.shown).enumerated()), id: \.offset) { index, entry in
                    Button {} label: { row(entry) }
                        .buttonStyle(LiveTVSettingsRowStyle(radius: 12, scale: 1.01, selected: false))
                        .focused($focus, equals: .entry(index))
                }
            }
            .padding(.vertical, 12)
        }
        .frame(maxHeight: .infinity)
        .focusSection()
    }

    private func row(_ entry: LiveTVNetworkEntry) -> some View {
        HStack(spacing: 18) {
            Text(entry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute().second()))
                .font(.liveTV(18).monospacedDigit()).frame(width: 230, alignment: .leading)
            Text(entry.service).font(.liveTV(19, .semibold)).frame(width: 200, alignment: .leading)
            Text(entry.endpoint).font(.liveTV(18)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: entry.status.map(String.init) ?? "–").font(.liveTV(18).monospacedDigit()).frame(width: 60)
            Text(entry.context).font(.liveTV(17)).lineLimit(1).frame(width: 330, alignment: .leading)
                .foregroundStyle(entry.unattended ? LiveTVTokens.Color.destructiveText : LiveTVTokens.Color.white(0.6))
            Text(verbatim: entry.unattended ? "⚠️" : "").frame(width: 30)
        }
        .padding(.horizontal, 18)
        .frame(height: 48)
    }

    private func button(_ title: String, _ symbol: String, _ id: Field, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LiveTVPillLabel(systemImage: symbol, title: title, height: 60, font: .liveTV(22, .semibold))
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
        .focused($focus, equals: id)
    }

    private func reload() async {
        let all = await Task.detached(priority: .userInitiated) { LiveTVNetworkLog.shared.all() }.value
        entries = all.reversed()
        summary = LiveTVNetworkLog.shared.summary(all, since: Date().addingTimeInterval(-86_400))
        loaded = true
    }

    private func t(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        LiveTVText.string(key, value)
    }
}

/// Send to iPhone for a log (the network log, or the playback log): a QR
/// code to a one-time address on this Apple TV that downloads the log as a
/// text file. Closed with the screen.
struct LiveTVLogShareView: View {
    /// The file's name before the date: "Silo Live TV network log".
    var fileStem = "Silo Live TV network log"
    /// The log's text (read off the main thread: the playback log can be
    /// several megabytes).
    var makeText: @Sendable () -> String = { LiveTVNetworkLog.shared.exportText() }
    var onClose: () -> Void

    @State private var url: URL?
    @State private var problem: String?
    @State private var sent = false
    @State private var link: LiveTVPhoneLink?

    var body: some View {
        ZStack {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            HStack(spacing: 70) {
                if let url {
                    LiveTVQRCode(text: url.absoluteString)
                        .frame(width: 420, height: 420)
                        .padding(24)
                        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white))
                } else if problem == nil {
                    ProgressView().tint(.white)
                }
                VStack(alignment: .leading, spacing: 22) {
                    Text(LiveTVText.string("livetv.netlog.send", "Send to iPhone")).font(.liveTV(46, .bold)).tracking(-1)
                    Text(problem ?? LiveTVText.string("livetv.netlog.scan",
                                                      "Scan the code with your iPhone's Camera on the same network to download the log as a text file."))
                        .font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                    if sent {
                        Label(LiveTVText.string("livetv.phone.sent", "Sent to your iPhone"), systemImage: "checkmark.circle.fill")
                            .font(.liveTV(22, .semibold)).foregroundStyle(.green)
                    }
                    Button { close() } label: {
                        Text(LiveTVText.string("livetv.phone.done", "Done")).font(.liveTV(24, .semibold))
                            .padding(.horizontal, 40).frame(height: 64)
                    }
                    .buttonStyle(LiveTVPrimaryStyle())
                }
                .frame(width: 620, alignment: .leading)
            }
            .foregroundStyle(.white)
        }
        .onExitCommand { close() }
        .task { await start() }
        .onDisappear { link?.stop(); link = nil }
        .task {
            // The link closes by itself after 15 minutes.
            try? await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            close()
        }
    }

    private func start() async {
        let make = makeText
        let text = await Task.detached(priority: .userInitiated) { make() }.value
        let day = Date().formatted(.iso8601.year().month().day())
        let newLink = LiveTVPhoneLink(mode: .send(Data(text.utf8), fileName: "\(fileStem) \(day).txt")) { event in
            switch event {
            case .ready(let address): url = address
            case .sent: sent = true
            case .noNetwork:
                problem = LiveTVText.string("livetv.phone.noNetwork", "This Apple TV isn't connected to a network.")
            case .failed:
                problem = LiveTVText.string("livetv.phone.failed", "The transfer couldn't start. Try again.")
            case .received: break
            }
        }
        link = newLink
        newLink?.start()
    }

    private func close() {
        link?.stop()
        link = nil
        onClose()
    }
}
#endif
