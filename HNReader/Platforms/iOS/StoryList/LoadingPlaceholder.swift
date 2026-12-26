import SwiftUI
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

struct LoadingPlaceholder: ViewModifier {
    let label: LocalizedStringKey?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .redacted(reason: .placeholder)
            .phaseAnimator(reduceMotion ? [false] : [false, true]) { content, dimmed in
                content.opacity(dimmed ? 0.72 : 1)
            } animation: { _ in
                .easeInOut(duration: 1.15)
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label ?? "")
            .accessibilityHidden(label == nil)
    }
}

struct CommentPlaceholder: View {
    private typealias Metrics = CommentThreadLayout
    let index: Int
    let label: LocalizedStringKey?

    private static func lines(at index: Int) -> Int { [3, 2, 4, 2][index % 4] }

    private static let lineHeight = ceil(UIFont.systemFont(ofSize: Metrics.bodyFontSize).lineHeight)

    static func height(at index: Int) -> CGFloat {
        let count = CGFloat(lines(at: index))
        return 2 * Metrics.verticalPadding + Metrics.headerHeight + Metrics.contentSpacing
            + count * lineHeight + (count - 1) * Metrics.bodyLineSpacing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.contentSpacing) {
            HStack(spacing: 8) {
                Circle().frame(width: Metrics.avatarSize, height: Metrics.avatarSize)
                RoundedRectangle(cornerRadius: 2)
                    .frame(width: index.isMultiple(of: 2) ? 64 : 48, height: 10)
                RoundedRectangle(cornerRadius: 2)
                    .frame(width: 50, height: 9)
                    .opacity(0.65)
            }
            .frame(height: Metrics.headerHeight)

            VStack(alignment: .leading, spacing: Metrics.bodyLineSpacing) {
                let count = Self.lines(at: index)
                ForEach(0 ..< count, id: \.self) { line in
                    RoundedRectangle(cornerRadius: 2)
                        .frame(height: 12)
                        .scaleEffect(x: line == count - 1 ? 0.55 : 1, y: 1, anchor: .leading)
                        .frame(height: Self.lineHeight)
                }
            }
            .padding(.leading, Metrics.bodyIndent)
        }
        .foregroundStyle(Color(uiColor: .systemGray4))
        .padding(.vertical, Metrics.verticalPadding)
        .modifier(LoadingPlaceholder(label: label))
    }
}
