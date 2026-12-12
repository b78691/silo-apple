#if os(tvOS)
import SwiftUI

/// Which group list Settings is editing.
struct GroupEditor: Identifiable, Equatable {
    enum Kind { case visible, locked }
    var accountID: String
    var kind: Kind
    var id: String { "\(accountID).\(kind)" }
}

/// A list of the provider's groups with a switch each: shown/hidden in the
/// guide, or locked behind the parental PIN.
struct LiveTVGroupListView: View {
    let editor: GroupEditor
    var onDone: () -> Void

    @State private var categories: [LiveTVCategory] = []
    @State private var selected: Set<String> = []

    var body: some View {
        ZStack(alignment: .topLeading) {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                Text(editor.kind == .visible ? LiveTVText.string("livetv.settings.visibleGroups", "Visible groups")
                     : LiveTVText.string("livetv.settings.lockedGroupsRow", "Locked groups"))
                    .font(.liveTV(46, .bold)).tracking(-1)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(categories) { category in
                            let on = isOn(category)
                            Button { toggle(category) } label: {
                                HStack {
                                    Text(LiveTVAccountStore.shared.displayName(of: category)).font(.liveTV(22, .medium)).lineLimit(1)
                                    Text(verbatim: "\(category.channelCount)").font(.liveTV(18)).opacity(0.55)
                                    Spacer()
                                    LiveTVSwitch(isOn: on)
                                }
                                .padding(.horizontal, 24)
                                .frame(height: 64)
                            }
                            .buttonStyle(LiveTVSettingsRowStyle(radius: 14, scale: 1.02, selected: false))
                        }
                    }
                    .padding(6)
                    .padding(.bottom, 80)
                }
                .frame(width: 1100)
            }
            .padding(.leading, 88)
            .padding(.top, 120)
            .foregroundStyle(.white)
        }
        .onExitCommand(perform: onDone)
        .task {
            categories = (try? await LiveTVStore.shared.categories(accountID: editor.accountID)) ?? []
            selected = editor.kind == .visible
                ? LiveTVAccountStore.shared.hiddenCategories(editor.accountID)
                : LiveTVAccountStore.shared.lockedCategories(editor.accountID)
        }
    }

    /// Visible: the switch is on when the group is shown. Locked: on when locked.
    private func isOn(_ c: LiveTVCategory) -> Bool {
        editor.kind == .visible ? !selected.contains(c.id) : selected.contains(c.id)
    }

    private func toggle(_ c: LiveTVCategory) {
        if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
        save()
    }

    private func save() {
        switch editor.kind {
        case .visible: LiveTVAccountStore.shared.setHiddenCategories(selected, accountID: editor.accountID)
        case .locked: LiveTVAccountStore.shared.setLockedCategories(selected, accountID: editor.accountID)
        }
    }
}

/// The 4-digit parental PIN (kept in the Keychain): set or change it from
/// Settings, or enter it to open a locked group. With no PIN set yet,
/// opening a locked group asks to choose one first.
struct LiveTVPINView: View {
    enum Mode { case set, verify }

    var mode: Mode = .set
    /// `true` when the PIN was saved, or entered correctly.
    var onDone: (Bool) -> Void

    @State private var pin = ""
    @State private var error: String?
    @FocusState private var focused: Bool
    private let saved = LiveTVKeychain.shared.parentalPIN

    private var isVerifying: Bool { mode == .verify && saved != nil }

    var body: some View {
        ZStack {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(spacing: 28) {
                Text(isVerifying ? LiveTVText.string("livetv.pin.enter", "Enter your PIN")
                     : LiveTVText.string("livetv.pin.title", "Choose a 4-digit PIN"))
                    .font(.liveTV(46, .bold)).tracking(-1)
                SecureField(LiveTVText.string("livetv.pin.prompt", "PIN"), text: $pin)
                    .keyboardType(.numberPad)
                    .font(.liveTV(30))
                    .frame(width: 400)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                if let error {
                    Text(error).font(.liveTV(21)).foregroundStyle(LiveTVTokens.Color.destructiveText)
                }
                HStack(spacing: 16) {
                    Button(isVerifying ? LiveTVText.string("livetv.pin.unlock", "Unlock")
                           : LiveTVText.string("livetv.pin.save", "Save PIN"), action: submit)
                        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                    if mode == .set, saved != nil {
                        Button(LiveTVText.string("livetv.pin.remove", "Remove PIN")) {
                            try? LiveTVKeychain.shared.setParentalPIN(nil)
                            onDone(true)
                        }
                        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12),
                                                      foreground: LiveTVTokens.Color.destructiveText))
                    }
                }
                .font(.liveTV(21, .semibold))
                // Full width, so Down from the field always reaches it.
                .frame(maxWidth: .infinity)
                .focusSection()
            }
            .foregroundStyle(.white)
        }
        .onExitCommand { onDone(false) }
        .onAppear { focused = true }
    }

    private func submit() {
        guard pin.count == 4, pin.allSatisfy(\.isNumber) else {
            error = LiveTVText.string("livetv.pin.invalid", "Enter exactly 4 digits.")
            return
        }
        if isVerifying {
            guard pin == saved else {
                error = LiveTVText.string("livetv.pin.wrong", "That PIN isn't right.")
                pin = ""
                return
            }
            onDone(true)
            return
        }
        do {
            try LiveTVKeychain.shared.setParentalPIN(pin)
            onDone(true)
        } catch {
            self.error = LiveTVText.string("livetv.pin.failed", "The PIN couldn't be saved.")
        }
    }
}
#endif
