import UIKit

extension UIView {
    func revealFromPlaceholder() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.3
        fade.toValue = 1
        fade.duration = 0.18
        layer.add(fade, forKey: "placeholderReveal")
    }
}
