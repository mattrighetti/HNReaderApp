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
    }
#endif
