#if os(tvOS)
import SwiftUI

/// Settings › Playback log: the in-depth record of Live TV playback
/// (`LiveTVPlaybackLog`), for sending to whoever is fixing a playback
/// problem. Shows its size and the latest lines; Send to iPhone downloads the
/// whole of it (the last 24 hours) as a text file, the same way as the
/// network log.
struct LiveTVPlaybackLogView: View {
    var onClose: () -> Void

    private enum Field: Hashable { case send, clear, done, line(Int) }

    @State private var lines: [String] = []
    @State private var bytes = 0
    @State private var loaded = false
    @State private var sharing = false
    @State private var confirmClear = false
    @FocusState private var focus: Field?

    /// Lines shown here (the download has all of them).
    private static let shown = 250

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("livetv.playlog.title", "Playback log")).font(.liveTV(46, .bold)).tracking(-1)
                    Text(t("livetv.playlog.explain",
                           "A detailed record of every stream Live TV plays (the player, the guide's preview and Multiview): how it started, what it is, how it's doing, and every stall, reconnect and error, with the player engine's own messages. Kept on this Apple TV for 24 hours, at most 8 MB, without logins, passwords or addresses."))
                        .font(.liveTV(20)).foregroundStyle(LiveTVTokens.Color.white(0.62))
                        .frame(maxWidth: 1500, alignment: .leading)
                }
                if loaded {
                    Text(lines.isEmpty
                         ? t("livetv.playlog.empty", "Nothing played in the last 24 hours.")
                         : t("livetv.playlog.size", "\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) on this Apple TV"))
                        .font(.liveTV(22, .semibold))
                }
                HStack(spacing: 16) {
                    button(t("livetv.netlog.send", "Send to iPhone"), "iphone.and.arrow.forward", .send) { sharing = true }
                    button(t("livetv.netlog.clear", "Clear"), "trash", .clear) { confirmClear = true }
                    button(t("livetv.phone.done", "Done"), "checkmark", .done) { onClose() }
                }
                .focusSection()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Button {} label: {
                                Text(verbatim: line)
                                    .font(.system(size: 17, design: .monospaced))
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 18).padding(.vertical, 8)
                            }
                            .buttonStyle(LiveTVSettingsRowStyle(radius: 10, scale: 1.005, selected: false))
                            .focused($focus, equals: .line(index))
                        }
                    }
                    .padding(.vertical, 12)
                }
                .frame(maxHeight: .infinity)
                .focusSection()
            }
            .padding(.horizontal, 88)
            .padding(.top, 70)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .onExitCommand { onClose() }
        .task { await reload(); focus = .send }
        .fullScreenCover(isPresented: $sharing) {
            LiveTVLogShareView(fileStem: "Silo Live TV playback log",
                               makeText: { LiveTVPlaybackLog.shared.exportText() }) { sharing = false }
        }
        .confirmationDialog(t("livetv.playlog.clearTitle", "Clear the playback log?"), isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button(t("livetv.netlog.clear", "Clear"), role: .destructive) {
                LiveTVPlaybackLog.shared.clear()
                Task { await reload() }
            }
        }
    }

    private func button(_ title: String, _ symbol: String, _ id: Field, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LiveTVPillLabel(systemImage: symbol, title: title, height: 60, font: .liveTV(22, .semibold))
        }
        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
        .focused($focus, equals: id)
    }

    /// The newest lines first, without the export's header.
    private func reload() async {
        let (text, size) = await Task.detached(priority: .userInitiated) {
            (LiveTVPlaybackLog.shared.exportText(), LiveTVPlaybackLog.shared.sizeOnDisk())
        }.value
        let all = text.split(separator: "\n").map(String.init)
        // The header ends at its first empty line (dropped by the split): log
        // lines start with the year.
        lines = Array(all.filter { $0.first?.isNumber == true }.suffix(Self.shown).reversed())
        bytes = size
        loaded = true
    }

    private func t(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        LiveTVText.string(key, value)
    }
}
#endif
