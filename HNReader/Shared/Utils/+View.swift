//
//  +View.swift
//  HNReader
//
//  Created by Mattia Righetti on 05/11/23.
//

import SwiftUI

#if os(macOS)
    import AppKit
#endif

extension View {
    func clickableCursor(enabled: Bool = true) -> some View {
        modifier(ClickableCursor(enabled: enabled))
    }

    func redactIfNull(_ obj: Any?) -> some View {
        switch obj {
        case .none:
            return modifier(ConditionalRedactedModifier(isRedacted: true))
        case .some:
            return modifier(ConditionalRedactedModifier(isRedacted: false))
        }
    }

    func solidCard(_ color: Color, cornerRadius: CGFloat) -> some View {
        background(
            color,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(PlatformColors.separator.opacity(0.55), lineWidth: 1)
        }
    }

    #if os(iOS)
        func readerFormBackground(_ appearance: AppState.Appearance) -> some View {
            scrollContentBackground(appearance == .system ? .automatic : .hidden)
                .background(appearance == .system ? Color.clear : appearance.background)
        }
    #endif

    #if os(macOS)
        @discardableResult
        func openInWindow(title: String, sender: Any?) -> NSWindow {
            let controller = NSHostingController(rootView: self)
            let win = NSWindow(contentViewController: controller)
            win.contentViewController = controller
            win.title = title
            win.makeKeyAndOrderFront(sender)
            return win
        }
    #endif
}

private struct ClickableCursor: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    let enabled: Bool

    func body(content: Content) -> some View {
        #if os(macOS)
            content.pointerStyle(enabled && isEnabled ? .link : nil)
        #else
            content
        #endif
    }
}
