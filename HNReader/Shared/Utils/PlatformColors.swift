import SwiftUI

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

enum PlatformColors {
    static var controlBackground: Color {
        #if os(macOS)
            Color(nsColor: .controlBackgroundColor)
        #else
            Color(uiColor: .secondarySystemBackground)
        #endif
    }

    static var textBackground: Color {
        #if os(macOS)
            Color(nsColor: .textBackgroundColor)
        #else
            Color(uiColor: .systemBackground)
        #endif
    }

    static var separator: Color {
        #if os(macOS)
            Color(nsColor: .separatorColor)
        #else
            Color(uiColor: .separator)
        #endif
    }
}

extension AppState {
    var readerBackground: Color {
        #if os(iOS)
            appearance.background
        #else
            PlatformColors.textBackground
        #endif
    }

    var readerControlBackground: Color {
        #if os(iOS)
            appearance.panelBackground ?? PlatformColors.controlBackground
        #else
            PlatformColors.controlBackground
        #endif
    }
}

#if os(iOS)
    extension AppState.Appearance {
        var colorScheme: ColorScheme? {
            switch self {
            case .system: nil
            case .white: .light
            case .black, .charcoal: .dark
            }
        }

        /// Shared by the reader, Settings swatches and offline article CSS.
        var rgb: (red: Int, green: Int, blue: Int)? {
            switch self {
            case .system: nil
            case .white: (255, 255, 255)
            case .black: (0, 0, 0)
            case .charcoal: (32, 33, 36)
            }
        }

        var background: Color {
            guard let (red, green, blue) = rgb else { return PlatformColors.textBackground }
            return Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
        }

        /// A raised surface for each fixed background. System keeps native grouped rows.
        var panelBackground: Color? {
            switch self {
            case .system: nil
            case .white: Color(red: 242 / 255, green: 242 / 255, blue: 247 / 255)
            case .black: Color(red: 28 / 255, green: 28 / 255, blue: 30 / 255)
            case .charcoal: Color(red: 48 / 255, green: 49 / 255, blue: 52 / 255)
            }
        }
    }

    extension View {
        func readerFormBackground(_ appearance: AppState.Appearance) -> some View {
            scrollContentBackground(appearance == .system ? .automatic : .hidden)
                .background(appearance == .system ? Color.clear : appearance.background)
        }
    }
#endif
