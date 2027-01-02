import UIKit

extension UIView {
    /// Fades a reused comment cell in after its placeholder content is replaced.
    /// Used by the iOS story and discussion list view controllers.
    func revealFromPlaceholder() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.3
        fade.toValue = 1
        fade.duration = 0.18
        layer.add(fade, forKey: "placeholderReveal")
    }
}
