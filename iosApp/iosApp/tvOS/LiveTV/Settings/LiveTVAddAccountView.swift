#if os(tvOS)
import SwiftUI

/// Add Xtream Account, full screen in the Live TV Settings style. Shown as
/// the Live TV tab's empty state and from Settings › Accounts.
///
/// Checking the login is one `player_api.php` request; the first sync then
/// makes at most three more.
struct LiveTVAddAccountView: View {
    /// Edit Account: the account to change. A blank password keeps the saved one.
    var editing: LiveTVAccount? = nil
    var focusRequest: Int = 0
    var isTopMenuFocused: Bool = false
    var onTopMenuFocusRequest: (() -> Void)?
    var onAdded: (LiveTVAccount) -> Void
    /// Restore from iPhone finished (not offered when editing): Live TV reloads.
    var onRestored: (() -> Void)? = nil

    enum Field: Hashable { case name, server, username, password, add, restore }

    @State private var name = ""
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isChecking = false
    @State private var error: String?
    @State private var phoneRestore = false
    @State private var phoneRestored = false
    @FocusState private var focus: Field?

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient
            if LiveTVTheme.shared.background == .silo {
                RadialGradient(colors: [Color(liveTVHex: "#2a5b8c").opacity(0.28), .clear],
                               center: UnitPoint(x: 0.85, y: 0), startRadius: 0, endRadius: 600 * 0.7)
                    .scaleEffect(x: 1000.0 / 600.0, y: 1, anchor: UnitPoint(x: 0.85, y: 0))
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(editing == nil ? LiveTVText.string("livetv.add.title", "Add Xtream Account")
                         : LiveTVText.string("livetv.edit.title", "Edit Account"))
                        .font(.liveTV(46, .bold)).tracking(-1)
                    Text(LiveTVText.string("livetv.add.subtitle", "Live TV only"))
                        .font(.liveTV(21)).foregroundStyle(LiveTVTokens.Color.white(0.6))
                }
                Text(LiveTVText.string(
                    "livetv.add.explain",
                    "Enter the details from your IPTV provider. Silo uses them only for live channels and the TV guide; Movies and Series always come from Silo Server."
                ))
                .font(.liveTV(21))
                .foregroundStyle(LiveTVTokens.Color.white(0.62))
                .frame(maxWidth: 1100, alignment: .leading)
                .padding(.top, 14)

                VStack(spacing: 4) {
                    field(.name, LiveTVText.string("livetv.add.name", "Name"), text: $name,
                          prompt: LiveTVText.string("livetv.add.namePrompt", "Home Provider"))
                    field(.server, LiveTVText.string("livetv.add.server", "Server URL"), text: $server,
                          prompt: "http://line.provider.tv:8080")
                    field(.username, LiveTVText.string("livetv.add.username", "Username"), text: $username, prompt: "")
                    field(.password, LiveTVText.string("livetv.add.password", "Password"), text: $password,
                          prompt: "", secure: true)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LiveTVTokens.Color.white(0.05)))
                .frame(width: 1100)
                .focusSection()
                .padding(.top, 40)

                HStack(spacing: 24) {
                    Button(action: add) {
                        HStack(spacing: 12) {
                            if isChecking { ProgressView().tint(Color.liveTVSelectionText) }
                            Text(isChecking ? LiveTVText.string("livetv.add.checking", "Checking…")
                                 : LiveTVText.string("livetv.add.add", "Add Account"))
                                .font(.liveTV(24, .semibold))
                        }
                        .padding(.horizontal, 34)
                        .frame(height: 64)
                    }
                    .buttonStyle(LiveTVPrimaryStyle())
                    .focused($focus, equals: .add)
                    .disabled(isChecking)

                    if editing == nil, onRestored != nil {
                        Button { phoneRestore = true } label: {
                            LiveTVPillLabel(systemImage: "iphone.and.arrow.forward",
                                            title: LiveTVText.string("livetv.add.restore", "Restore from iPhone"),
                                            height: 64, font: .liveTV(24, .semibold), horizontalPadding: 34)
                        }
                        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                        .focused($focus, equals: .restore)
                        .disabled(isChecking)
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.liveTV(21, .medium))
                            .foregroundStyle(LiveTVTokens.Color.destructiveText)
                    }
                    Spacer(minLength: 0)
                }
                // The button sits left of the text boxes, with no horizontal
                // overlap, so a plain Down from Password found nothing. As a
                // full-width focus section the row is always "below".
                .frame(width: 1100, alignment: .leading)
                .contentShape(Rectangle())
                .focusSection()
                .padding(.top, 36)

                Text(LiveTVText.string("livetv.add.contentNote", "Content: Live TV only"))
                    .font(.liveTV(16))
                    .foregroundStyle(LiveTVTokens.Color.white(0.55))
                    .padding(.top, 28)
            }
            .padding(.leading, LiveTVTokens.Guide.pageMargin)
            .padding(.top, 160)
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .ignoresSafeArea()
        .onExitCommand { onTopMenuFocusRequest?() }
        .fullScreenCover(isPresented: $phoneRestore, onDismiss: {
            if phoneRestored { phoneRestored = false; onRestored?() }
        }) {
            LiveTVPhoneBackupView(kind: .restore) { restored in
                phoneRestored = restored
                phoneRestore = false
            }
        }
        .onAppear {
            guard let editing, server.isEmpty else { return }
            name = editing.name
            server = editing.server
            username = editing.username
        }
        .task(id: focusRequest) {
            guard !isTopMenuFocused else { return }
            await Task.yield()
            guard !Task.isCancelled, !isTopMenuFocused else { return }
            focus = .name
        }
    }

    @ViewBuilder
    private func field(_ id: Field, _ label: String, text: Binding<String>, prompt: String, secure: Bool = false) -> some View {
        let isFocused = focus == id
        HStack(spacing: 24) {
            Text(label)
                .font(.liveTV(22, .medium))
                .frame(width: 260, alignment: .leading)
            Group {
                if secure {
                    SecureField(prompt, text: text)
                } else {
                    TextField(prompt, text: text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(id == .server ? .URL : .default)
                }
            }
            .font(.liveTV(22))
            .focused($focus, equals: id)
            .submitLabel(id == .password ? .done : .next)
            // Done on the keyboard moves on; from Password to Add Account.
            .onSubmit {
                switch id {
                case .name: focus = .server
                case .server: focus = .username
                case .username: focus = .password
                case .password, .add, .restore: focus = .add
                }
            }
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 64)
        .foregroundStyle(isFocused ? Color.liveTVSelectionText : .white)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(isFocused ? LiveTVTheme.shared.selection.fill : AnyShapeStyle(Color.clear)))
        .scaleEffect(isFocused ? 1.02 : 1)
        .animation(LiveTVTokens.focusSpring, value: isFocused)
    }

    private func add() {
        error = nil
        let effectivePassword = password.isEmpty
            ? (editing.flatMap { LiveTVKeychain.shared.password(for: $0.id) } ?? "") : password
        guard let credentials = XtreamCredentials(server: server, username: username, password: effectivePassword) else {
            error = LiveTVText.string("livetv.add.invalid", "Enter a server URL, username and password.")
            return
        }
        // The same login twice would share one connection limit and sync
        // everything twice; say so before any request is made.
        if let existing = LiveTVAccountStore.shared.existingAccount(for: credentials, excluding: editing?.id) {
            error = LiveTVText.string("livetv.add.duplicate", "This login is already added as \(existing.name).")
            return
        }
        isChecking = true
        Task { @MainActor in
            defer { isChecking = false }
            let probe = XtreamClient(accountID: "probe", credentials: credentials, retry: .none)
            do {
                _ = try await probe.accountInfo()
                if var account = editing {
                    let loginChanged = account.server != credentials.server.absoluteString
                        || account.username != credentials.username
                    account.name = name.isEmpty ? account.name : name
                    account.server = credentials.server.absoluteString
                    account.username = credentials.username
                    try LiveTVAccountStore.shared.update(account, password: credentials.password)
                    if loginChanged {
                        // New server or login: the cached lineup belongs to the old one.
                        await LiveTVSyncService.shared.cancel(accountID: account.id)
                        try? await LiveTVStore.shared.removeAccount(account.id)
                    } else {
                        // Same login, maybe a renewed password: an old failure's
                        // backoff must not hold back the first sync with it.
                        await LiveTVSyncService.shared.credentialsChanged(accountID: account.id)
                    }
                    // The next request uses the new details.
                    await LiveTVClientRegistry.shared.remove(accountID: account.id)
                    onAdded(account)
                } else {
                    let account = try LiveTVAccountStore.shared.add(name: name, credentials: credentials)
                    onAdded(account)
                }
            } catch let failure as XtreamError {
                error = LiveTVErrorText.message(for: failure)
            } catch {
                self.error = LiveTVText.string("livetv.add.saveFailed", "The account couldn't be saved.")
            }
        }
    }
}

/// User-facing text for provider errors.
enum LiveTVErrorText {
    static func message(for error: XtreamError) -> String {
        switch error {
        case .notAuthorized(let status):
            if let status, status.lowercased() == "expired" {
                return LiveTVText.string("livetv.error.expired", "This account has expired.")
            }
            return LiveTVText.string("livetv.error.login", "The provider rejected this username or password.")
        case .http(let status):
            return LiveTVText.string("livetv.error.http", "The provider answered with an error (\(status)).")
        case .transport:
            return LiveTVText.string("livetv.error.network", "Couldn't reach the provider. Check the server URL.")
        case .invalidResponse:
            return LiveTVText.string("livetv.error.invalid", "The server didn't answer like an Xtream Codes provider.")
        case .cancelled:
            return LiveTVText.string("livetv.error.cancelled", "Cancelled.")
        }
    }
}
#endif
