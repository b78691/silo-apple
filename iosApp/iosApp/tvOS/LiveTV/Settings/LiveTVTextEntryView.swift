#if os(tvOS)
import SwiftUI

/// A one-field form in the Live TV style: rename a channel, name a group,
/// enter a guide address. Done on the keyboard moves to Save; Back cancels.
struct LiveTVTextEntryView: View {
    var title: String
    var prompt: String
    var initial: String = ""
    var keyboard: UIKeyboardType = .default
    var note: String? = nil
    /// The text (trimmed), or nil when cancelled.
    var onDone: (String?) -> Void

    private enum Field: Hashable { case text, save, cancel }
    @State private var text = ""
    @FocusState private var focus: Field?

    var body: some View {
        ZStack {
            LiveTVTokens.backgroundGradient.ignoresSafeArea()
            VStack(spacing: 30) {
                Text(title).font(.liveTV(46, .bold)).tracking(-1)
                TextField(prompt, text: $text)
                    .font(.liveTV(28))
                    .textInputAutocapitalization(keyboard == .URL ? .never : .words)
                    .autocorrectionDisabled()
                    .keyboardType(keyboard)
                    .submitLabel(.done)
                    .onSubmit { focus = .save }
                    .focused($focus, equals: .text)
                    .frame(width: 1000)
                if let note {
                    Text(note).font(.liveTV(20)).foregroundStyle(LiveTVTokens.Color.white(0.6))
                        .multilineTextAlignment(.center).frame(width: 1000)
                }
                HStack(spacing: 18) {
                    Button { onDone(text.trimmingCharacters(in: .whitespacesAndNewlines)) } label: {
                        Text(LiveTVText.string("livetv.entry.save", "Save"))
                            .font(.liveTV(24, .semibold))
                            .padding(.horizontal, 40)
                            .frame(height: 64)
                    }
                    .buttonStyle(LiveTVPrimaryStyle())
                    .focused($focus, equals: .save)
                    Button { onDone(nil) } label: {
                        Text(LiveTVText.string("livetv.entry.cancel", "Cancel"))
                            .font(.liveTV(24, .semibold))
                            .padding(.horizontal, 34)
                            .frame(height: 64)
                    }
                    .buttonStyle(LiveTVFocusStyle(background: LiveTVTokens.Color.white(0.12), foreground: .white))
                    .focused($focus, equals: .cancel)
                }
                // Full width, so Down from the field always reaches it.
                .frame(maxWidth: .infinity)
                .focusSection()
            }
            .foregroundStyle(.white)
        }
        .onExitCommand { onDone(nil) }
        .onAppear {
            text = initial
            focus = .text
        }
    }
}
#endif
