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
                                    Text(category.name).font(.liveTV(22, .medium)).lineLimit(1)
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
        .onExitCommand { save(); onDone() }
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
    }

    private func save() {
        switch editor.kind {
        case .visible: LiveTVAccountStore.shared.setHiddenCategories(selected, accountID: editor.accountID)
        case .locked: LiveTVAccountStore.shared.setLockedCategories(selected, accountID: editor.accountID)
        }
    }
}

/// Set or change the 4-digit parental PIN (kept in the Keychain).
struct LiveTVPINView: View {
    var onDone: () -> Void
    @State private var pin = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(spacing: 28) {
                Text(LiveTVText.string("livetv.pin.title", "Choose a 4-digit PIN"))
                    .font(.liveTV(46, .bold)).tracking(-1)
                SecureField(LiveTVText.string("livetv.pin.prompt", "PIN"), text: $pin)
                    .keyboardType(.numberPad)
                    .font(.liveTV(30))
                    .frame(width: 400)
                    .focused($focused)
                    .onSubmit(save)
                if let error {
                    Text(error).font(.liveTV(21)).foregroundStyle(LiveTVTokens.Color.destructiveText)
                }
                HStack(spacing: 16) {
                    Button(LiveTVText.string("livetv.pin.save", "Save PIN"), action: save)
                        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                    if LiveTVKeychain.shared.parentalPIN != nil {
                        Button(LiveTVText.string("livetv.pin.remove", "Remove PIN")) {
                            try? LiveTVKeychain.shared.setParentalPIN(nil)
                            onDone()
                        }
                        .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12),
                                                      foreground: LiveTVTokens.Color.destructiveText))
                    }
                }
                .font(.liveTV(21, .semibold))
            }
            .foregroundStyle(.white)
        }
        .onExitCommand(perform: onDone)
        .onAppear { focused = true }
    }

    private func save() {
        guard pin.count == 4, pin.allSatisfy(\.isNumber) else {
            error = LiveTVText.string("livetv.pin.invalid", "Enter exactly 4 digits.")
            return
        }
        do {
            try LiveTVKeychain.shared.setParentalPIN(pin)
            onDone()
        } catch {
            self.error = LiveTVText.string("livetv.pin.failed", "The PIN couldn't be saved.")
        }
    }
}
#endif
