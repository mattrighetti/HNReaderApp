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
    /// Shows the platform's link cursor when this view is interactive.
    /// Used throughout the shared comment and story views, plus macOS navigation controls.
    func clickableCursor(enabled: Bool = true) -> some View {
        modifier(ClickableCursor(enabled: enabled))
    }

    /// Applies placeholder redaction when an optional value is absent.
    /// Used by the loading-placeholder preview in `ConditionalRedactedModifier.swift`.
    func redactIfNull(_ obj: Any?) -> some View {
        switch obj {
        case .none:
            return modifier(ConditionalRedactedModifier(isRedacted: true))
        case .some:
            return modifier(ConditionalRedactedModifier(isRedacted: false))
        }
    }

    /// Draws a rounded card background and separator border.
    /// Used by `UserDetailView` for the profile summary and activity cards.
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
        /// Applies the reader's appearance to a SwiftUI form or scroll container.
        /// Used by the iOS settings screen and comment image export screen.
        func readerFormBackground(_ appearance: AppState.Appearance) -> some View {
            scrollContentBackground(appearance == .system ? .automatic : .hidden)
                .background(appearance == .system ? Color.clear : appearance.background)
        }
    #endif

    #if os(macOS)
        /// Presents this view in a new macOS window.
        /// No current in-tree caller uses this helper. It remains available for macOS features
        /// that need to promote a view into its own window.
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
