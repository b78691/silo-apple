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

    func makeUIView(context: Context) -> CatcherView { CatcherView() }

    func updateUIView(_ view: CatcherView, context: Context) {
        view.onHold = onHold
        view.isActive = isActive
    }

    static func dismantleUIView(_ view: CatcherView, coordinator: ()) {
        view.uninstall()
    }

    final class CatcherView: UIView {
        var onHold: (() -> Void)?
        var isActive = false { didSet { recognizer?.isEnabled = isActive } }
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
            hold.isEnabled = isActive
            window.addGestureRecognizer(hold)
            recognizer = hold
        }

        func uninstall() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        @objc private func held(_ r: UILongPressGestureRecognizer) {
            guard r.state == .began, isActive else { return }
            onHold?()
        }
    }
}
#endif
