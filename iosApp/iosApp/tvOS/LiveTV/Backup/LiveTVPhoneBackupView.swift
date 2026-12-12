#if os(tvOS)
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Back up to iPhone / Restore from iPhone (Settings › Backup, and the Add
/// Account page on a fresh install).
///
/// Back up: choose a password → the TV encrypts everything in Live TV with
/// it → a QR code; scanning it on a phone on the same network downloads the
/// file. Restore: a QR code → the phone's upload page → the password, typed
/// on the TV → what's in the backup → Restore.
///
/// Passwords are only ever typed on the TV and never cross the network; only
/// the encrypted file does. The web link works only while this screen is open
/// (at most 15 minutes) and only at the random address in the code.
struct LiveTVPhoneBackupView: View {
    enum Kind: String, Identifiable {
        case backup, restore
        var id: String { rawValue }
    }

    var kind: Kind
    /// `true` when a backup was restored (Live TV must reload).
    var onClose: (Bool) -> Void

    private enum Step {
        case choosePassword
        case working(String)
        case code(URL)
        case enterPassword(Data)
        case confirm(LiveTVBackupFile.Contents)
        case done
        case problem(String)
    }

    private enum Field: Hashable { case first, second, primary, secondary }

    @State private var step: Step = .working("")
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @State private var link: LiveTVPhoneLink?
    @State private var sent = false
    @FocusState private var focus: Field?

    private static let linkLifetime: UInt64 = 15 * 60

    var body: some View {
        ZStack {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            content
                .frame(width: 1200)
                .foregroundStyle(.white)
        }
        .onExitCommand { close(restored: false) }
        .onAppear {
            switch kind {
            case .backup: show(.choosePassword)
            case .restore: startLink(.receive)
            }
        }
        .onDisappear { stopLink() }
    }

    // MARK: Screens

    @ViewBuilder
    private var content: some View {
        switch step {
        case .choosePassword:
            VStack(spacing: 28) {
                heading(t("livetv.phone.backupTitle", "Back up to iPhone"))
                note(t("livetv.phone.passwordExplain",
                       "Choose a password for this backup. The file is encrypted with it, so nobody can open it without the password. Keep it safe: a backup can't be restored without it."))
                secureField(t("livetv.phone.passwordPrompt", "Password (at least 8 characters)"), text: $password, field: .first) {
                    focus = .second
                }
                secureField(t("livetv.phone.confirmPrompt", "Type the password again"), text: $confirmation, field: .second) {
                    createBackup()
                }
                errorText
                buttons(primary: t("livetv.phone.continue", "Continue"), action: createBackup)
            }
        case .working(let message):
            VStack(spacing: 28) {
                ProgressView().tint(.white).scaleEffect(1.4)
                if !message.isEmpty { note(message) }
            }
        case .code(let url):
            codeScreen(url)
        case .enterPassword:
            VStack(spacing: 28) {
                heading(t("livetv.phone.enterTitle", "Enter the backup's password"))
                note(t("livetv.phone.enterExplain", "The password you chose when you made this backup."))
                secureField(t("livetv.phone.passwordShort", "Password"), text: $password, field: .first) {
                    openBackup()
                }
                errorText
                buttons(primary: t("livetv.phone.open", "Open Backup"), action: openBackup)
            }
        case .confirm(let contents):
            confirmScreen(contents)
        case .done:
            VStack(spacing: 28) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 80)).foregroundStyle(.green)
                heading(t("livetv.phone.restoredTitle", "Live TV is restored"))
                note(t("livetv.phone.restoredExplain",
                       "Your accounts, favourites, groups and settings are back. Channels and the guide download again now."))
                buttons(primary: t("livetv.phone.done", "Done"), secondary: nil) { close(restored: true) }
            }
        case .problem(let message):
            VStack(spacing: 28) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 64))
                    .foregroundStyle(LiveTVTokens.Color.destructiveText)
                note(message)
                buttons(primary: t("livetv.phone.close", "Close"), secondary: nil) { close(restored: false) }
            }
        }
    }

    private func codeScreen(_ url: URL) -> some View {
        HStack(alignment: .center, spacing: 70) {
            LiveTVQRCode(text: url.absoluteString)
                .frame(width: 440, height: 440)
                .padding(24)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white))
            VStack(alignment: .leading, spacing: 24) {
                Text(kind == .backup ? t("livetv.phone.scanBackupTitle", "Scan with your iPhone")
                     : t("livetv.phone.restoreTitle", "Restore from iPhone"))
                    .font(.liveTV(46, .bold)).tracking(-1)
                Text(kind == .backup
                     ? t("livetv.phone.scanBackup",
                         "Point your iPhone's Camera at the code and open the link. Your iPhone must be on the same network as this Apple TV. Download the file and keep it in Files.")
                     : t("livetv.phone.scanRestore",
                         "Point your iPhone's Camera at the code and open the link, then choose your backup file. Your iPhone must be on the same network as this Apple TV."))
                    .font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.7))
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: url.absoluteString)
                    .font(.system(size: 20, design: .monospaced)).foregroundStyle(LiveTVTokens.Color.white(0.5))
                    .lineLimit(1).minimumScaleFactor(0.6)
                Label(status, systemImage: sent ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                    .font(.liveTV(22, .semibold))
                    .foregroundStyle(sent ? Color.green : LiveTVTokens.Color.white(0.85))
                buttons(primary: kind == .backup && sent ? t("livetv.phone.done", "Done") : t("livetv.entry.cancel", "Cancel"),
                        secondary: nil) { close(restored: false) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 600, alignment: .leading)
        }
        .task(id: url) {
            try? await Task.sleep(nanoseconds: Self.linkLifetime * 1_000_000_000)
            guard !Task.isCancelled else { return }
            stopLink()
            show(.problem(t("livetv.phone.expired", "The link has closed. Open this screen again for a new code.")))
        }
    }

    private var status: String {
        switch kind {
        case .backup:
            return sent ? t("livetv.phone.sent", "Sent to your iPhone") : t("livetv.phone.waiting", "Waiting for your iPhone…")
        case .restore:
            return t("livetv.phone.waitingFile", "Waiting for the backup file…")
        }
    }

    private func confirmScreen(_ contents: LiveTVBackupFile.Contents) -> some View {
        let names = contents.accounts.map(\.name)
        let replacing = !LiveTVAccountStore.shared.accounts.isEmpty
        return VStack(spacing: 28) {
            heading(t("livetv.phone.confirmTitle", "Restore this backup?"))
            VStack(alignment: .leading, spacing: 14) {
                summaryRow("calendar", t("livetv.phone.made", "Made \(LiveTVSettingsModel.backupTime(contents.createdAt))"))
                summaryRow("person.2.fill", names.isEmpty ? t("livetv.phone.noAccounts", "No accounts")
                           : t("livetv.phone.accounts", "Accounts: \(names.joined(separator: ", "))"))
                summaryRow("star.fill", t("livetv.phone.favourites", "\(contents.favouriteCount) favourite channels"))
            }
            .padding(28)
            .frame(width: 900, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LiveTVTokens.Color.white(0.06)))
            if replacing {
                note(t("livetv.phone.replaces", "This replaces everything in Live TV on this Apple TV."))
            }
            buttons(primary: t("livetv.phone.restore", "Restore")) { restore(contents) }
        }
    }

    // MARK: Pieces

    private func heading(_ text: String) -> some View {
        Text(text).font(.liveTV(46, .bold)).tracking(-1).multilineTextAlignment(.center)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.liveTV(22)).foregroundStyle(LiveTVTokens.Color.white(0.7))
            .multilineTextAlignment(.center).frame(width: 1000).fixedSize(horizontal: false, vertical: true)
    }

    private func summaryRow(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.liveTV(24)).lineLimit(2)
    }

    @ViewBuilder
    private var errorText: some View {
        if let error {
            Text(error).font(.liveTV(21)).foregroundStyle(LiveTVTokens.Color.destructiveText)
        }
    }

    private func secureField(_ prompt: String, text: Binding<String>, field: Field, submit: @escaping () -> Void) -> some View {
        SecureField(prompt, text: text)
            .font(.liveTV(28))
            .frame(width: 800)
            .focused($focus, equals: field)
            .submitLabel(.done)
            .onSubmit(submit)
    }

    private func buttons(primary: String, secondary: String? = LiveTVText.string("livetv.entry.cancel", "Cancel"),
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 18) {
            Button(action: action) {
                Text(primary).font(.liveTV(24, .semibold)).padding(.horizontal, 40).frame(height: 64)
            }
            .buttonStyle(LiveTVPrimaryStyle())
            .focused($focus, equals: .primary)
            if let secondary {
                Button { close(restored: false) } label: {
                    Text(secondary).font(.liveTV(24, .semibold)).padding(.horizontal, 34).frame(height: 64)
                }
                .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                .focused($focus, equals: .secondary)
            }
        }
        // Full width, so Down from a field always reaches it.
        .frame(maxWidth: .infinity)
        .focusSection()
    }

    private func t(_ key: StaticString, _ value: String.LocalizationValue) -> String {
        LiveTVText.string(key, value)
    }

    // MARK: Flow

    private func show(_ next: Step) {
        error = nil
        step = next
        switch next {
        case .choosePassword, .enterPassword: focus = .first
        case .code, .confirm, .done, .problem: focus = .primary
        case .working: focus = nil
        }
    }

    private func close(restored: Bool) {
        stopLink()
        password = ""
        confirmation = ""
        onClose(restored)
    }

    private func createBackup() {
        guard password.count >= LiveTVBackupFile.minimumPasswordLength else {
            error = t("livetv.phone.tooShort", "Use at least 8 characters.")
            focus = .first
            return
        }
        guard password == confirmation else {
            error = t("livetv.phone.mismatch", "The two passwords don't match.")
            confirmation = ""
            focus = .second
            return
        }
        let chosen = password
        password = ""
        confirmation = ""
        show(.working(t("livetv.phone.encrypting", "Encrypting your backup…")))
        Task {
            let file = await Task.detached(priority: .userInitiated) {
                try? LiveTVBackupFile.encrypt(LiveTVBackupFile.collect(), password: chosen)
            }.value
            guard let file else {
                show(.problem(t("livetv.phone.encryptFailed", "The backup couldn't be made. Try again.")))
                return
            }
            startLink(.send(file, fileName: LiveTVBackupFile.fileName()))
        }
    }

    private func openBackup() {
        guard case .enterPassword(let data) = step, !password.isEmpty else { return }
        let typed = password
        password = ""
        show(.working(t("livetv.phone.opening", "Opening the backup…")))
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LiveTVBackupFile.decrypt(data, password: typed) }
            }.value
            switch result {
            case .success(let contents):
                show(.confirm(contents))
            case .failure(let failure):
                switch failure as? LiveTVBackupFile.Failure {
                case .wrongPassword?:
                    show(.enterPassword(data))
                    error = t("livetv.phone.wrongPassword", "That password isn't right.")
                case .newerVersion?:
                    show(.problem(t("livetv.phone.newer", "This backup was made by a newer version of Silo. Update Silo, then try again.")))
                default:
                    show(.problem(t("livetv.phone.damaged", "This backup file is damaged and can't be opened.")))
                }
            }
        }
    }

    private func restore(_ contents: LiveTVBackupFile.Contents) {
        show(.working(t("livetv.phone.restoring", "Restoring…")))
        Task {
            do {
                try await LiveTVPhoneRestore.apply(contents)
                show(.done)
            } catch {
                show(.problem(t("livetv.phone.restoreFailed", "The backup couldn't be restored. Nothing was changed.")))
            }
        }
    }

    // MARK: Link

    private func startLink(_ mode: LiveTVPhoneLink.Mode) {
        stopLink()
        sent = false
        show(.working(t("livetv.phone.starting", "Getting a code ready…")))
        let newLink = LiveTVPhoneLink(mode: mode) { event in handle(event) }
        guard let newLink else {
            show(.problem(t("livetv.phone.failed", "The transfer couldn't start. Try again.")))
            return
        }
        link = newLink
        newLink.start()
    }

    private func stopLink() {
        link?.stop()
        link = nil
    }

    private func handle(_ event: LiveTVPhoneLink.Event) {
        guard link != nil else { return }
        switch event {
        case .ready(let url):
            show(.code(url))
        case .sent:
            sent = true
        case .received(let data):
            // One file per code: nothing else is accepted once it's here.
            stopLink()
            show(.enterPassword(data))
        case .noNetwork:
            stopLink()
            show(.problem(t("livetv.phone.noNetwork", "This Apple TV isn't connected to a network.")))
        case .failed:
            stopLink()
            show(.problem(t("livetv.phone.failed", "The transfer couldn't start. Try again.")))
        }
    }
}

/// Puts a phone backup in place and has every part of Live TV read it again,
/// so the guide opens on the restored accounts without restarting Silo.
@MainActor
enum LiveTVPhoneRestore {
    static func apply(_ contents: LiveTVBackupFile.Contents) async throws {
        let oldIDs = LiveTVAccountStore.shared.accounts.map(\.id)
        for id in oldIDs { await LiveTVSyncService.shared.cancel(accountID: id) }
        try LiveTVBackupFile.apply(contents)

        LiveTVAccountStore.shared.reloadFromDefaults()
        LiveTVChannelPrefs.shared.reloadFromDefaults()
        LiveTVFormatMemory.shared.reloadFromDefaults()
        LiveTVReminders.shared.reloadFromDefaults()
        LiveTVTheme.shared.reloadFromDefaults()
        SportsCenter.shared.reloadFromDefaults()
        LiveMatchStatsMemory.shared.keyChanged()

        // Logins may have changed: the next request uses the restored ones,
        // and the cache of accounts that are gone is dropped.
        let newIDs = Set(contents.accounts.map(\.id))
        for id in Set(oldIDs).union(newIDs) { await LiveTVClientRegistry.shared.remove(accountID: id) }
        for id in oldIDs where !newIDs.contains(id) { try? await LiveTVStore.shared.removeAccount(id) }
        // The Keychain copy follows at once.
        LiveTVBackup.shared.saveNow()
    }
}

/// A QR code drawn crisp at any size (Core Image's generator).
struct LiveTVQRCode: View {
    var text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                .accessibilityHidden(true)
        }
    }

    private static let context = CIContext()

    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cgImage = context.createCGImage(output, from: output.extent)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
#endif
