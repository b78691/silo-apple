#if os(tvOS)
import SwiftUI
import UIKit

/// Pressing and holding Select while a programme is focused: reports the
/// hold, so the guide opens its menu (Add to Favourites, Remind me, …) as a
/// dialog of its own.
///
/// A context menu attached to each programme cell lost its action when the
/// grid redrew under it while it was open (a batch of listings landing just
/// after a move, the 30-second clock), so the choice did nothing. The dialog
/// belongs to the guide and holds the channel it was opened for, so redraws
/// can't take its buttons away.
///
/// Recognizing cancels the press, so the held programme doesn't also play.
/// A short press is never delayed.
struct LiveTVSelectHoldCatcher: UIViewRepresentable {
    /// Off whenever focus isn't on a programme, so a hold elsewhere does
    /// what it always did.
    var isActive: Bool
    var onHold: () -> Void

    static let holdDuration: TimeInterval = 0.5

    /// When the last hold was recognized. The focused programme's button
    /// sees the same press, and its click on release would play the channel
    /// behind the menu; the guide ignores a click this soon after a hold.
    @MainActor private static var lastHold: Date?

    @MainActor static func justHeld(now: Date = Date()) -> Bool {
        guard let lastHold else { return false }
        return now.timeIntervalSince(lastHold) < 10
    }

    @MainActor static func noteHold(at date: Date? = Date()) { lastHold = date }

    func makeUIView(context: Context) -> CatcherView { CatcherView() }

    func updateUIView(_ view: CatcherView, context: Context) {
        view.onHold = onHold
        view.isActive = isActive
    }

    static func dismantleUIView(_ view: CatcherView, coordinator: ()) {
        view.uninstall()
    }

    /// The recognizer stays switched on and checks `isActive` when the hold
    /// is recognized. Switching it off and on as focus moved cancelled a
    /// hold whenever the guide redrew during the press (a programme cell
    /// focused while the track was still scrolling), so the menu didn't open.
    /// It also recognizes alongside every other recognizer: the focused
    /// button's own press handling, or the scroll views', must never be able
    /// to make it wait or fail.
    final class CatcherView: UIView, UIGestureRecognizerDelegate {
        var onHold: (() -> Void)?
        var isActive = false
        private var recognizer: UILongPressGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            uninstall()
            guard let window else { return }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            hold.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            // Presses only: the touch surface keeps moving focus.
            hold.allowedTouchTypes = []
            hold.minimumPressDuration = LiveTVSelectHoldCatcher.holdDuration
            hold.cancelsTouchesInView = true
            hold.delaysTouchesBegan = false
            hold.delaysTouchesEnded = false
            hold.delegate = self
            window.addGestureRecognizer(hold)
            recognizer = hold
        }

        func uninstall() {
            if let recognizer {
                // Removed mid-hold (the screen went while Select was down):
                // no .ended will come, so let clicks through again instead of
                // ignoring them for the rest of `justHeld`'s 10 seconds.
                let midHold = recognizer.state == .began || recognizer.state == .changed
                recognizer.view?.removeGestureRecognizer(recognizer)
                if midHold, LiveTVSelectHoldCatcher.justHeld() {
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        LiveTVSelectHoldCatcher.noteHold(at: nil)
                    }
                }
            }
            recognizer = nil
        }

        /// Decided when the hold is reached, not when the press starts.
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === recognizer ? isActive : super.gestureRecognizerShouldBegin(gestureRecognizer)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { false }

        @objc private func held(_ r: UILongPressGestureRecognizer) {
            switch r.state {
            case .began:
                guard isActive else { return }
                LiveTVSelectHoldCatcher.noteHold()
                onHold?()
            case .ended, .cancelled, .failed:
                // The click that ends the hold arrives just after this; let
                // it be ignored, then clicks play again.
                guard LiveTVSelectHoldCatcher.justHeld() else { return }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    LiveTVSelectHoldCatcher.noteHold(at: nil)
                }
            default:
                break
            }
        }
    }
}
#endif
